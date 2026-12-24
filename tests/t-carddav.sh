#!/bin/sh
# carddav: every command against a local DAV server (tests/dav-server.rb)
# -- books, list and its filter and every book, show, add, set, edit and
# its conflict, import, delete, backup and backup -A -- the credentials,
# --backup, --dry-run, --json, and the refusals, each checked to have
# changed nothing.
# shellcheck source=tests/lib.sh
. "$(dirname -- "$0")/lib.sh"

if ! ruby_ready; then
    pass "skipped: no ruby 3.4 with nokogiri here"
    finish
    exit
fi

export TZ=UTC HOME="$tmp/home" EDITOR=false
unset CARDDAV_USER CARDDAV_PASSWORD EMAIL
mkdir -p "$HOME"

user=u@example.org
books=$tmp/dav/dav/addressbooks/user/$user
mkdir -p "$books/Default" "$books/Work"
printf 'kind=addressbook\ndisplayname=Personal\n' > "$books/Default/.props"
printf 'kind=addressbook\ndisplayname=Colleagues\n' > "$books/Work/.props"
# card FILE LINE... — a vCard 3.0 of those lines in a file.
card() {
    card_file=$1
    shift
    {
        printf 'BEGIN:VCARD\r\nVERSION:3.0\r\n'
        for line; do printf '%s\r\n' "$line"; done
        printf 'END:VCARD\r\n'
    } > "$card_file"
}
card "$books/Default/ada.vcf" UID:ada-1 'FN:Ada Lovelace' \
    'N:Lovelace;Ada;;;' 'EMAIL;TYPE=home:ada@example.org' \
    'NICKNAME:Countess'
card "$books/Default/alan.vcf" UID:alan-1 'FN:Alan Turing' \
    'N:Turing;Alan;;;' 'EMAIL;TYPE=work:alan@example.org' 'TEL:+44 1'
card "$books/Work/grace.vcf" UID:grace-1 'FN:Grace Hopper' \
    'N:Hopper;Grace;;;' 'ORG:Navy'

dav_server "$tmp/dav"
url=http://127.0.0.1:$dav_port/dav/addressbooks/user/$user/Default/
dav() {
    : > "$dav_log"
    run carddav -u "$user" -p secret -U "$url" "$@"
}
verbs() {
    awk '{ printf "%s%s", sep, $1; sep = " " }' "$dav_log"
}

# --- reading ---------------------------------------------------------------

dav books
check_eq "$out" "Default	Personal
Work	Colleagues" "books: id and name"

dav list
check_rc 0 "list: succeeds"
check_eq "$out" "ada-1	Ada Lovelace	ada@example.org
alan-1	Alan Turing	alan@example.org" "list: UID, name and emails, by name"
dav list countess
check_eq "$out" "ada-1	Ada Lovelace	ada@example.org" \
    "list REGEX: matches the nickname, any case"
dav -A list
check_eq "$out" "Personal	ada-1	Ada Lovelace	ada@example.org
Personal	alan-1	Alan Turing	alan@example.org
Colleagues	grace-1	Grace Hopper	" "-A list: every book, its name first"
dav -j list
# shellcheck disable=SC2016  # Ruby, not shell
check_eq "$(printf '%s' "$out" | ruby -rjson -e \
    'puts JSON.parse($stdin.read).map { it["fn"] }.join(",")')" \
    "Ada Lovelace,Alan Turing" "-j list: a JSON array of the contacts"

dav show alan@example
check_in "$out" "TEL:+44 1" "show REGEX: matched by email"
dav show a
check_rc 1 "show, a regex matching several: exit 1"
check_in "$err" "a is ambiguous" "show, several: said so"
dav show nobody
check_rc 1 "show, no match: exit 1"
check_in "$err" "no contact matches nobody" "show, no match: said so"

# --- changing --------------------------------------------------------------

dav add --fn 'Jean-Paul Sartre' -e jp@example.org -t '+33 1' -o 'Les Temps'
check_rc 0 "add: succeeds"
new=$(grep -l '^FN:Jean-Paul Sartre' "$books/Default"/*.vcf)
check_in "$(cat "$new")" "N:Sartre;Jean-Paul;;;" "add: N made from --fn"
check_in "$(cat "$new")" "EMAIL;TYPE=home:jp@example.org" "add -e"
check_in "$(cat "$new")" "TEL;TYPE=cell:+33 1" "add -t"
check_in "$(cat "$new")" "ORG:Les Temps" "add -o"
check_in "$(cat "$dav_log")" "if-none-match=*" "add: create only"

dav -n add --fn 'Dry Run'
check_in "$out" "FN:Dry Run" "-n add: the card printed"
check_not_in "$(verbs)" "PUT" "-n add: nothing stored"

dav -B"$tmp/kept" set ada-1 -e ada@work.example -s 'NICKNAME:Enchantress'
check_rc 0 "set: succeeds"
check_in "$(cat "$books/Default/ada.vcf")" "ada@work.example" \
    "set -e: an email added"
check_in "$(cat "$books/Default/ada.vcf")" "ada@example.org" \
    "set -e: the old email kept"
check_in "$(cat "$books/Default/ada.vcf")" "NICKNAME:Enchantress" \
    "set -s: replaced"
check_not_in "$(cat "$books/Default/ada.vcf")" "Countess" "set -s: the old one gone"
check_in "$(cat "$books/Default/ada.vcf")" "REV:" "set: REV stamped"
check_in "$(cat "$dav_log")" 'if-match="' "set: updates only that version"
check_in "$(cat "$tmp/kept"/ada-1-*.vcf)" "Countess" \
    "-B: the server's version kept before the change"

dav set alan-1 -d 'EMAIL;TYPE=home'
check_in "$err" "matched nothing" "set -d, nothing matching: warned"
check_in "$(cat "$books/Default/alan.vcf")" "alan@example.org" \
    "set -d, nothing matching: the email kept"

cat > "$tmp/ed-rename" <<'EOF'
#!/bin/sh
awk '{ sub(/^FN:Alan Turing/, "FN:Alan M. Turing"); print }' "$1" \
    > "$1.new" && mv -f -- "$1.new" "$1"
EOF
EDITOR="sh $tmp/ed-rename" dav edit alan-1
check_rc 0 "edit: succeeds"
check_in "$(cat "$books/Default/alan.vcf")" "FN:Alan M. Turing" \
    "edit: the editor's change stored"
EDITOR=true dav edit alan-1
check_in "$err" "unchanged" "edit, nothing changed: said so"
check_not_in "$(verbs)" "PUT" "edit, nothing changed: nothing stored"

cat > "$tmp/ed-race" <<EOF
#!/bin/sh
printf 'X-OTHER:1\r\n' >> "$books/Default/ada.vcf"
awk '{ sub(/^FN:Ada Lovelace/, "FN:Ada King"); print }' "\$1" \
    > "\$1.new" && mv -f -- "\$1.new" "\$1"
EOF
# The kept copy goes under the suite's own directory, not /tmp.
mkdir -p "$tmp/kept-copies"
export TMPDIR="$tmp/kept-copies"
EDITOR="sh $tmp/ed-race" dav edit ada-1
unset TMPDIR
check_rc 1 "edit, changed on the server meanwhile: exit 1"
check_in "$err" "the card changed on the server; your edits are kept in" \
    "edit, a conflict: said so, and the copy named"
kept=$(printf '%s\n' "$err" | sed -n 's/.*kept in //p')
check_in "$(cat "$kept" 2> /dev/null)" "FN:Ada King" \
    "edit, a conflict: the edits kept"
check_in "$(cat "$books/Default/ada.vcf")" "FN:Ada Lovelace" \
    "edit, a conflict: the server's version untouched"

card "$tmp/import.vcf" UID:alan-1 'FN:Alan Turing' 'EMAIL:at@example.org'
card "$tmp/import-new.vcf" UID:kurt-1 'FN:Kurt Godel'
dav import "$tmp/import.vcf" "$tmp/import-new.vcf"
check_rc 0 "import: succeeds"
check_in "$(cat "$books/Default/alan.vcf")" "at@example.org" \
    "import: a known UID updates its card"
check_in "$(cat "$books/Default"/*.vcf)" "UID:kurt-1" \
    "import: a new UID creates"
check_in "$(grep -l UID:kurt-1 "$books/Default"/*.vcf | xargs cat)" \
    "N:Godel;Kurt;;;" "import: a card without N gets one"

dav delete kurt
check_rc 0 "delete: succeeds"
check_not_in "$(cat "$books/Default"/*.vcf)" "UID:kurt-1" "delete: gone"

dav backup -
check_eq "$(printf '%s\n' "$out" | grep -c '^BEGIN:VCARD')" 3 \
    "backup -: every card of the book"
mkdir -p "$tmp/all"
dav -A backup "$tmp/all"
check_rc 0 "backup -A DIR: succeeds"
check_in "$(cat "$tmp/all"/Work-*.vcf)" "UID:grace-1" \
    "backup -A: one file per book"
dav -A backup -
check_rc 2 "backup -A -: exit 2"
dav -A backup "$tmp/nowhere"
check_rc 1 "backup -A, not a directory: exit 1"

# --- the options' order, -d's matching, edit's checks, import's encoding ---

card "$books/Default/hedy.vcf" UID:hedy-1 'FN:Hedy Lamarr' \
    'N:Lamarr;Hedy;;;' 'EMAIL;TYPE=home:hedy@old.example' \
    'EMAIL;TYPE=work,pref:hedy@work.example'
dav set hedy-1 -d EMAIL -e hedy@new.example
check_in "$(cat "$books/Default/hedy.vcf")" "hedy@new.example" \
    "set -d EMAIL -e: -d first, so the new email stays"
check_not_in "$(cat "$books/Default/hedy.vcf")" "hedy@old.example" \
    "set -d EMAIL -e: the old emails gone"

card "$books/Default/hedy.vcf" UID:hedy-1 'FN:Hedy Lamarr' \
    'N:Lamarr;Hedy;;;' 'EMAIL;TYPE=home:hedy@old.example' \
    'EMAIL;TYPE=work,pref:hedy@work.example'
dav set hedy-1 -d 'EMAIL;TYPE=work'
check_not_in "$(cat "$books/Default/hedy.vcf")" "hedy@work.example" \
    "set -d PROP;PARAM: matches a value inside a comma list"
check_in "$(cat "$books/Default/hedy.vcf")" "hedy@old.example" \
    "set -d PROP;PARAM: the other line kept"
saved=$(cat "$books/Default/hedy.vcf")
dav set hedy-1 -d 'EMAIL;TYPE=fax'
check_in "$err" "matched nothing" "set -d matching nothing: said so"
check_not_in "$(verbs)" "PUT" "set -d matching nothing, alone: nothing stored"
check_eq "$(cat "$books/Default/hedy.vcf")" "$saved" \
    "set -d matching nothing, alone: the card unchanged"

# A file edit refuses is offered back to the editor when a terminal can
# be asked; without one, the edits are kept and the tool fails.
if (: < /dev/tty) 2> /dev/null; then
    pass "skipped: edit's refusals, since a terminal would be asked"
else
    cat > "$tmp/ed-empty" <<'EOF'
#!/bin/sh
: > "$1"
EOF
    cat > "$tmp/ed-nofn" <<'EOF'
#!/bin/sh
grep -v '^FN:' "$1" > "$1.new"; mv -f -- "$1.new" "$1"
EOF
    cat > "$tmp/ed-nouid" <<'EOF'
#!/bin/sh
grep -v '^UID:' "$1" > "$1.new"; mv -f -- "$1.new" "$1"
EOF
    export TMPDIR="$tmp/kept-copies"
    for ed in empty nofn nouid; do
        EDITOR="sh $tmp/ed-$ed" dav edit hedy-1
        check_rc 1 "edit, the file left $ed: exit 1"
        check_in "$err" "your edits are kept in" "edit, $ed: the copy named"
        check_not_in "$(verbs)" "PUT" "edit, $ed: nothing stored"
        check_eq "$(cat "$books/Default/hedy.vcf")" "$saved" \
            "edit, $ed: the card unchanged"
    done
    cat > "$tmp/ed-latin1" <<'EOF'
#!/bin/sh
awk '/^FN:/ { printf "FN:Ren\351\n"; next } { print }' "$1" > "$1.new"
mv -f -- "$1.new" "$1"
EOF
    EDITOR="sh $tmp/ed-latin1" dav edit hedy-1
    unset TMPDIR
    check_rc 1 "edit, a file not in UTF-8: exit 1"
    check_in "$err" "your edits are kept in" \
        "edit, a file not in UTF-8: the copy named"
    check_not_in "$(verbs)" "PUT" "edit, a file not in UTF-8: nothing stored"
fi

printf 'BEGIN:VCARD\r\nVERSION:3.0\r\nUID:l-1\r\nFN:Ren\351\r\nEND:VCARD\r\n' \
    > "$tmp/latin1.vcf"
dav import "$tmp/latin1.vcf"
check_rc 1 "import, a file not in UTF-8: exit 1"
check_in "$err" "$tmp/latin1.vcf: not UTF-8" \
    "import, a file not in UTF-8: the file named"
check_not_in "$(verbs)" "PUT" "import, a file not in UTF-8: nothing stored"

# A byte order mark, as Windows editors write one, is not part of the
# first card.
{
    printf '\357\273\277'
    printf 'BEGIN:VCARD\r\nVERSION:3.0\r\nUID:bom-1\r\nFN:Bom One\r\nEND:VCARD\r\n'
    printf 'BEGIN:VCARD\r\nVERSION:3.0\r\nUID:bom-2\r\nFN:Bom Two\r\nEND:VCARD\r\n'
} > "$tmp/bom.vcf"
dav import "$tmp/bom.vcf"
check_rc 0 "import: a BOM before the first card: succeeds"
check_in "$(cat "$books/Default"/*.vcf)" "UID:bom-1" \
    "import: a BOM before the first card: that card stored"
check_in "$(cat "$books/Default"/*.vcf)" "UID:bom-2" \
    "import: a BOM before the first card: the next one stored"

# An empty EDITOR is unset, as for a shell: vi edits.
mkdir -p "$tmp/vibin"
cat > "$tmp/vibin/vi" <<'EOF'
#!/bin/sh
awk '{ sub(/^FN:Bom Two/, "FN:Bom Deux"); print }' "$1" \
    > "$1.new" && mv -f -- "$1.new" "$1"
EOF
chmod +x "$tmp/vibin/vi"
export EDITOR='' PATH="$tmp/vibin:$PATH"
dav edit bom-2
export EDITOR=false PATH="${PATH#"$tmp/vibin:"}"
check_rc 0 "edit, an empty EDITOR: succeeds"
check_in "$(cat "$books/Default"/*.vcf)" "FN:Bom Deux" \
    "edit, an empty EDITOR: vi edits, as when unset"

# --- credentials -----------------------------------------------------------

printf 'machine 127.0.0.1 login netrc@example.org password fromfile\n' \
    > "$HOME/.netrc"
: > "$dav_log"
run carddav -U "$url" books
check_rc 0 "a netrc entry: succeeds"
check_in "$(cat "$dav_log")" "user=netrc@example.org" \
    "a netrc entry: the login of the URL's host"
export CARDDAV_USER=env@example.org CARDDAV_PASSWORD=envpw
: > "$dav_log"
run carddav -U "$url" books
check_in "$(cat "$dav_log")" "user=env@example.org" \
    "CARDDAV_USER: before the netrc entry"
unset CARDDAV_USER CARDDAV_PASSWORD
rm -f -- "$HOME/.netrc"
run carddav -U "$url" books < /dev/null
check_rc 1 "no user anywhere: exit 1"
check_in "$err" "no user given" "no user anywhere: said so"
printf 'machine mail.example.org login other@example.org password x\n' \
    > "$HOME/.netrc"
: > "$dav_log"
run carddav -U "$url" books < /dev/null
check_rc 1 "an entry for another host only: exit 1"
check_in "$err" "an entry for 127.0.0.1 in" \
    "an entry for another host only: the host looked for named"
check_eq "$(cat "$dav_log")" "" "an entry for another host only: nothing asked"
run carddav books < /dev/null
check_rc 1 "no -U and no user: exit 1"
check_in "$err" "no user given (--user, CARDDAV_USER or EMAIL), and no --url" \
    "no -U and no user: said so, before looking up any server"
rm -f -- "$HOME/.netrc"

# netrc(5): the default entry serves a host no machine entry names, and
# a macdef's body runs to the next blank line.
printf 'machine mail.example.org login a@example.org password x\n%s\n' \
    'default login anonymous password me@' > "$HOME/.netrc"
run carddav -u "$user" -p secret -U "$url" books
check_rc 0 "a netrc default entry, -u and -p given: succeeds"
printf 'default login dflt@example.org password fromdefault\n' \
    > "$HOME/.netrc"
: > "$dav_log"
run carddav -U "$url" books
check_in "$(cat "$dav_log")" "user=dflt@example.org" \
    "a netrc default entry: the fallback for a host no entry names"
printf 'macdef init\nmachine 127.0.0.1 login macro@example.org\n\n%s\n' \
    'machine 127.0.0.1 login netrc@example.org password fromfile' \
    > "$HOME/.netrc"
: > "$dav_log"
run carddav -U "$url" books
check_in "$(cat "$dav_log")" "user=netrc@example.org" \
    "a netrc macdef: its body skipped, up to the blank line"
# A double-quoted word may hold spaces; \" is a quote and \\ a backslash.
printf '%s\n' \
    'machine 127.0.0.1 login netrc@example.org password "a b\"c\\d"' \
    > "$HOME/.netrc"
: > "$dav_log"
run carddav -U "$url" books
check_rc 0 "a netrc quoted password: succeeds"
check_in "$(cat "$dav_log")" 'password=a b"c\d' \
    "a netrc quoted password: spaces, a quote and a backslash kept"
# Text right after a closing quote is the next word, as auth-source has it.
printf '%s\n' \
    'machine 127.0.0.1 login "netrc@example.org"password "x y"' \
    > "$HOME/.netrc"
: > "$dav_log"
run carddav -U "$url" books
check_rc 0 "a netrc word after a closing quote: succeeds"
check_in "$(cat "$dav_log")" "user=netrc@example.org " \
    "a netrc word after a closing quote: the quoted login"
check_in "$(cat "$dav_log")" "password=x y" \
    "a netrc word after a closing quote: the next word, the password"
printf '%s\n' \
    'machine 127.0.0.1 login netrc@example.org password "never shown' \
    > "$HOME/.netrc"
: > "$dav_log"
run carddav -U "$url" books
check_rc 1 "a netrc unterminated quote: exit 1"
check_in "$err" "$HOME/.netrc: unterminated double quote" \
    "a netrc unterminated quote: the file named"
check_not_in "$err" "never shown" \
    "a netrc unterminated quote: the line not echoed"
check_eq "$(cat "$dav_log")" "" "a netrc unterminated quote: nothing asked"
rm -f -- "$HOME/.netrc"

# $EMAIL: after CARDDAV_USER and the entry's login, before nothing else.
export EMAIL=mail@example.org CARDDAV_PASSWORD=envpw
: > "$dav_log"
run carddav -U "$url" books
check_rc 0 "EMAIL: succeeds"
check_in "$(cat "$dav_log")" "user=mail@example.org" \
    "EMAIL: the user when nothing else names one"
printf 'machine 127.0.0.1 login netrc@example.org password fromfile\n' \
    > "$HOME/.netrc"
: > "$dav_log"
run carddav -U "$url" books
check_in "$(cat "$dav_log")" "user=netrc@example.org" \
    "EMAIL: after the login of the URL host's entry"
rm -f -- "$HOME/.netrc"
export CARDDAV_USER=env@example.org
: > "$dav_log"
run carddav -U "$url" books
check_in "$(cat "$dav_log")" "user=env@example.org" "EMAIL: after CARDDAV_USER"
export CARDDAV_USER=
: > "$dav_log"
run carddav -U "$url" books
check_in "$(cat "$dav_log")" "user=mail@example.org" \
    "an empty CARDDAV_USER: as if unset, EMAIL the user"
unset CARDDAV_USER
export EMAIL=nodomain
run carddav books < /dev/null
check_rc 1 "EMAIL, no -U: the server looked up from it"
check_in "$err" "user has no domain" \
    "EMAIL, no -U: its domain is where the server is looked for"
export EMAIL=
run carddav books < /dev/null
check_in "$err" "no user given" "an empty EMAIL: no user"
unset EMAIL CARDDAV_PASSWORD

# --- refusals --------------------------------------------------------------

for args in '' 'bogus' '--nope list' 'add' 'add -e x@y' 'show' 'import'; do
    # shellcheck disable=SC2086  # each case is a word list
    dav $args
    check_rc 2 "refuses [$args] as a usage error"
    check_not_in "$(verbs)" "PUT" "refuses [$args]: nothing stored"
done
run carddav -h
check_rc 0 "-h: exit 0"
check_in "$out" "Usage: carddav" "-h: the usage"

finish
