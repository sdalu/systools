#!/bin/sh
# caldav: every command against a local DAV server (tests/dav-server.rb)
# -- calendars, list and its window, filter, limit, tasks and every
# calendar, show, add, set, edit and its conflict, import, delete,
# backup, props -- the credentials, --backup, --dry-run, --json, and
# the refusals, each checked to have changed nothing.
# shellcheck source=tests/lib.sh
. "$(dirname -- "$0")/lib.sh"

if ! ruby_ready; then
    pass "skipped: no ruby 3.4 with nokogiri here"
    finish
    exit
fi

export TZ=UTC HOME="$tmp/home" EDITOR=false
unset CALDAV_USER CALDAV_PASSWORD EMAIL
mkdir -p "$HOME"

user=u@example.org
cals=$tmp/dav/dav/calendars/user/$user
mkdir -p "$cals/Default" "$cals/Work" "$cals/Tasks"
printf 'kind=calendar\ndisplayname=Personal\ncomponents=VEVENT,VTODO\n' \
    > "$cals/Default/.props"
printf 'kind=calendar\ndisplayname=Work\ncomponents=VEVENT\n' \
    > "$cals/Work/.props"
printf 'kind=calendar\ndisplayname=Tasks\ncomponents=VTODO\n' \
    > "$cals/Tasks/.props"
# event FILE UID SUMMARY DTSTART DTEND [LINE...] — a VEVENT in a file.
event() {
    ev_file=$1
    shift
    {
        printf 'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//test//EN\r\n'
        printf 'BEGIN:VEVENT\r\nUID:%s\r\nSUMMARY:%s\r\n' "$1" "$2"
        printf 'DTSTART%s\r\nDTEND%s\r\n' "$3" "$4"
        shift 4
        for line; do printf '%s\r\n' "$line"; done
        printf 'END:VEVENT\r\nEND:VCALENDAR\r\n'
    } > "$ev_file"
}
event "$cals/Default/dentist.ics" dentist-1 Dentist \
    :20261110T090000Z :20261110T100000Z 'LOCATION:Rue du Port'
event "$cals/Default/team.ics" team-1 'Team meeting' \
    :20261112T140000Z :20261112T150000Z 'CATEGORIES:Work'
event "$cals/Default/holiday.ics" holiday-1 Holiday \
    ';VALUE=DATE:20261224' ';VALUE=DATE:20261226'
event "$cals/Work/review.ics" review-1 Review \
    :20261111T100000Z :20261111T110000Z
printf '%s\r\n' BEGIN:VCALENDAR VERSION:2.0 BEGIN:VTODO UID:milk-1 \
    'SUMMARY:Buy milk' DUE:20261111T180000Z STATUS:NEEDS-ACTION \
    END:VTODO END:VCALENDAR > "$cals/Default/milk.ics"

dav_server "$tmp/dav"
url=http://127.0.0.1:$dav_port/dav/calendars/user/$user/Default/
cal() {
    : > "$dav_log"
    run caldav -u "$user" -p secret -U "$url" "$@"
}
# verbs: the verbs the server was asked, one line.
verbs() {
    awk '{ printf "%s%s", sep, $1; sep = " " }' "$dav_log"
}
nov='-f 2026-11-01 -t 2026-11-30'

# --- reading ---------------------------------------------------------------

run caldav -u "$user" -p secret -U "$url" calendars
check_eq "$out" "Default	Personal	VEVENT,VTODO
Tasks	Tasks	VTODO
Work	Work	VEVENT" "calendars: id, name and components"

# shellcheck disable=SC2086  # $nov is two options
cal $nov list
check_rc 0 "list: succeeds"
check_eq "$out" "2026-11-10 09:00-10:00	Dentist	dentist-1
2026-11-12 14:00-15:00	Team meeting	team-1" \
    "list: the events of the window, in order; the task left out"
check_in "$(cat "$dav_log")" "user=$user" "list: the user is sent"
cal -f 2026-12-01 -t 2026-12-31 list
check_eq "$out" "2026-12-24..2026-12-25	Holiday	holiday-1" \
    "list: an all-day event ends on its last day, inclusive"
# shellcheck disable=SC2086
cal $nov list work
check_eq "$out" "2026-11-12 14:00-15:00	Team meeting	team-1" \
    "list REGEX: matches the categories, any case"
# shellcheck disable=SC2086
cal $nov -N 1 list
check_eq "$out" "2026-11-10 09:00-10:00	Dentist	dentist-1" "-N 1: the first only"
# shellcheck disable=SC2086
cal $nov -A list
check_eq "$out" "Personal	2026-11-10 09:00-10:00	Dentist	dentist-1
Work	2026-11-11 10:00-11:00	Review	review-1
Personal	2026-11-12 14:00-15:00	Team meeting	team-1" \
    "-A: every calendar holding events, labelled, merged in order"
cal -T list
check_eq "$out" "2026-11-11 18:00	NEEDS-ACTION	Buy milk	milk-1" \
    "-T list: the tasks, every one without a window"
printf '%s\r\n' BEGIN:VCALENDAR VERSION:2.0 BEGIN:VTODO UID:tax-1 \
    'SUMMARY:Tax return' DTSTART:20261101T090000Z DUE:20261120T120000Z \
    STATUS:IN-PROCESS END:VTODO END:VCALENDAR > "$cals/Default/tax.ics"
cal -T list
check_eq "$out" "2026-11-11 18:00	NEEDS-ACTION	Buy milk	milk-1
2026-11-20 12:00	IN-PROCESS	Tax return	tax-1" \
    "-T list: a task with a start shows its due date, and sorts on it"
rm -f -- "$cals/Default/tax.ics"
# shellcheck disable=SC2086
cal $nov -j list
check_rc 0 "-j list: succeeds"
# shellcheck disable=SC2016  # Ruby, not shell
check_eq "$(printf '%s' "$out" | ruby -rjson -e \
    'puts JSON.parse($stdin.read).map { it["summary"] }.join(",")')" \
    "Dentist,Team meeting" "-j list: a JSON array of the events"

cal show dentist-1
check_in "$out" "LOCATION:Rue du Port" "show UID: the event's iCalendar"
cal show 'dent'
check_in "$out" "UID:dentist-1" "show REGEX: one summary matched"
cal show 'e'
check_rc 1 "show, a regex matching several: exit 1"
check_in "$err" "e is ambiguous" "show, several: said so"
check_in "$err" "dentist-1" "show, several: listed"
cal show nothing-like-it
check_rc 1 "show, no match: exit 1"
check_in "$err" "no event matches nothing-like-it" "show, no match: said so"

# --- changing --------------------------------------------------------------

cal add -S Lunch --start '2026-11-13 12:00' --duration 1h30m -l Canteen
check_rc 0 "add: succeeds"
check_in "$out" "created " "add: reported"
new=$(grep -l '^SUMMARY:Lunch' "$cals/Default"/*.ics)
check_in "$(cat "$new")" "DTSTART;TZID=UTC:20261113T120000" \
    "add: the start, in the local zone"
check_in "$(cat "$new")" "DTEND;TZID=UTC:20261113T133000" \
    "add: --duration gives the end"
check_in "$(cat "$new")" "LOCATION:Canteen" "add: -l"
check_eq "${new##*/}" "$(sed -n 's/^UID:\(.*\)\r$/\1/p' "$new").ics" \
    "add: stored under its new UID"
check_in "$(cat "$dav_log")" "PUT" "add: stored"
check_in "$(cat "$dav_log")" "if-none-match=*" "add: create only"

cal -n add -S Dry --start '2026-11-14 12:00'
check_in "$out" "SUMMARY:Dry" "-n add: the event printed"
check_not_in "$(verbs)" "PUT" "-n add: nothing stored"

cal add -T -S 'Call back' --due '2026-11-15 17:00'
check_rc 0 "add -T: a task"
check_in "$(cat "$cals/Default"/*.ics)" "DUE;TZID=UTC:20261115T170000" \
    "add -T: --due"

cal add -S Wrong --start '2026-11-14 12:00' --due '2026-11-15 17:00'
check_rc 2 "add --due, an event: exit 2"
check_in "$err" "--due does not apply to an event" \
    "add --due, an event: said so"
check_not_in "$(verbs)" "PUT" "add --due, an event: nothing stored"
saved=$(cat "$cals/Default/milk.ics")
for opt in --end --duration; do
    case $opt in
        --end) value='2026-11-12 10:00' ;;
        *) value=1h ;;
    esac
    cal set milk-1 "$opt" "$value"
    check_rc 2 "set $opt, a task: exit 2"
    check_in "$err" "$opt does not apply to a task" \
        "set $opt, a task: said so"
    check_eq "$(cat "$cals/Default/milk.ics")" "$saved" \
        "set $opt, a task: the task unchanged"
done

cal -B"$tmp/kept" set dentist-1 -l 'Rue Neuve' --alarm 15m
check_rc 0 "set: succeeds"
check_in "$(cat "$cals/Default/dentist.ics")" "LOCATION:Rue Neuve" \
    "set -l: the location replaced"
check_not_in "$(cat "$cals/Default/dentist.ics")" "Rue du Port" \
    "set -l: the old location gone"
check_in "$(cat "$cals/Default/dentist.ics")" "TRIGGER:-PT15M" \
    "set --alarm: a reminder"
check_not_in "$(cat "$cals/Default/dentist.ics")" "SEQUENCE:" \
    "set with no new time: SEQUENCE left alone"
check_in "$(cat "$dav_log")" 'if-match="' "set: updates only that version"
check_in "$(cat "$tmp/kept"/dentist-1-*.ics)" "Rue du Port" \
    "-B: the server's version kept before the change"

cal set dentist-1 --start '2026-11-10 11:00'
check_in "$(cat "$cals/Default/dentist.ics")" "DTEND;TZID=UTC:20261110T120000" \
    "set --start alone: the length kept"
check_in "$(cat "$cals/Default/dentist.ics")" "SEQUENCE:1" \
    "set --start: SEQUENCE raised, for attendees"

saved=$(cat "$cals/Default/dentist.ics")
cal set dentist-1 --end '2026-11-10 08:00'
check_rc 2 "set, an end before the start: exit 2"
check_in "$err" "is not after the start" "an end before the start: said so"
check_eq "$(cat "$cals/Default/dentist.ics")" "$saved" \
    "an end before the start: nothing changed"
check_not_in "$(verbs)" "PUT" "an end before the start: nothing stored"

cal set team-1 -d CATEGORIES -a 'CATEGORIES:Board'
check_in "$(cat "$cals/Default/team.ics")" "CATEGORIES:Board" "set -d -a: added"
check_not_in "$(cat "$cals/Default/team.ics")" "CATEGORIES:Work" \
    "set -d: removed"

cat > "$tmp/ed-rename" <<'EOF'
#!/bin/sh
awk '{ sub(/^SUMMARY:Team meeting/, "SUMMARY:Team sync"); print }' "$1" \
    > "$1.new" && mv -f -- "$1.new" "$1"
EOF
EDITOR="sh $tmp/ed-rename" cal edit team-1
check_rc 0 "edit: succeeds"
check_in "$(cat "$cals/Default/team.ics")" "SUMMARY:Team sync" \
    "edit: the editor's change stored"
EDITOR=true cal edit team-1
check_in "$err" "unchanged" "edit, nothing changed: said so"
check_not_in "$(verbs)" "PUT" "edit, nothing changed: nothing stored"

# An editor that also changes the event on the server, as another
# client would meanwhile: the stale version must not be overwritten.
cat > "$tmp/ed-race" <<EOF
#!/bin/sh
printf 'X-OTHER:1\r\n' >> "$cals/Default/team.ics"
sh "$tmp/ed-rename" "\$1"
EOF
awk '{ sub(/SUMMARY:Team sync/, "SUMMARY:Team meeting"); print }' \
    "$cals/Default/team.ics" > "$tmp/t" && mv "$tmp/t" "$cals/Default/team.ics"
# The kept copy goes under the suite's own directory, not /tmp.
mkdir -p "$tmp/kept-copies"
export TMPDIR="$tmp/kept-copies"
EDITOR="sh $tmp/ed-race" cal edit team-1
unset TMPDIR
check_rc 1 "edit, changed on the server meanwhile: exit 1"
check_in "$err" "the event changed on the server; your edits are kept in" \
    "edit, a conflict: said so, and the copy named"
kept=$(printf '%s\n' "$err" | sed -n 's/.*kept in //p')
check_in "$(cat "$kept" 2> /dev/null)" "SUMMARY:Team sync" \
    "edit, a conflict: the edits kept"
check_in "$(cat "$cals/Default/team.ics")" "X-OTHER:1" \
    "edit, a conflict: the server's version untouched"

event "$tmp/import.ics" dentist-1 'Dentist (moved)' \
    :20261117T090000Z :20261117T100000Z
event "$tmp/import-new.ics" gym-1 Gym :20261118T070000Z :20261118T080000Z
cal import "$tmp/import.ics" "$tmp/import-new.ics"
check_rc 0 "import: succeeds"
check_in "$(cat "$cals/Default/dentist.ics")" "SUMMARY:Dentist (moved)" \
    "import: a known UID updates its event"
check_in "$(cat "$cals/Default"/*.ics)" "UID:gym-1" "import: a new UID creates"

cal delete gym
check_rc 0 "delete: succeeds"
check_not_in "$(cat "$cals/Default"/*.ics)" "UID:gym-1" "delete: gone"
check_in "$(cat "$dav_log")" 'DELETE' "delete: asked"

cd -- "$tmp" || exit 1
run caldav -u "$user" -p secret -U "$url" backup
cd -- "$top" || exit 1
backup=$(ls "$tmp"/Default-*.ics 2> /dev/null)
check_in "$err" "events saved to" "backup: said so"
check_eq "$(grep -c '^BEGIN:VCALENDAR' "$backup")" 1 \
    "backup: one VCALENDAR"
check_in "$(cat "$backup")" "UID:holiday-1" "backup: every event, any date"
cal backup -
check_in "$out" "UID:dentist-1" "backup -: to stdout"

cal props
check_eq "$out" "$(printf 'name\tPersonal\ncolor\t\ndescription\t')" \
    "props: name, colour and description, unset ones empty"
cal props --name Home --color 00ff00 -D 'Mine'
check_in "$out" "name	Home" "props --name: set"
check_in "$out" "color	#00ff00" "props --color: set, with its #"
check_in "$(cat "$cals/Default/.props")" "calendar-description=Mine" \
    "props -D: set"
cal props -D ''
check_not_in "$(cat "$cals/Default/.props")" "calendar-description" \
    "props -D '': removed"
cal props --color red
check_rc 2 "props --color red: exit 2"
cal props --color '#'
check_rc 2 "props --color '#', no digits: exit 2"
cal props --color '#12345'
check_rc 2 "props --color, five digits: exit 2"
cal props --color '#abc'
check_in "$out" "color	#abc" "props --color: three digits, #RGB, set"
cp "$cals/Default/.props" "$tmp/props.saved"
echo refused=displayname >> "$cals/Default/.props"
cal props --name Refused
check_rc 1 "props, refused by a server writing D:: exit 1"
check_in "$err" "PROPPATCH refused: displayname (403)" \
    "props, refused by a server writing D:: the property named"
mv -f -- "$tmp/props.saved" "$cals/Default/.props"

# --- the options' order, times and series ----------------------------------

event "$cals/Default/loc.ics" loc-1 Loc \
    :20261120T090000Z :20261120T100000Z 'LOCATION:Old'
cal set loc-1 -d LOCATION -l New
check_in "$(cat "$cals/Default/loc.ics")" "LOCATION:New" \
    "set -d LOCATION -l: -d first, so the new location stays"

event "$cals/Default/tag.ics" tag-1 Tag \
    :20261120T110000Z :20261120T120000Z 'X-TAG;TYPE=work,pref:w' \
    'X-TAG;TYPE=home:h'
cal set tag-1 -d 'X-TAG;TYPE=work'
check_not_in "$(cat "$cals/Default/tag.ics")" "X-TAG;TYPE=work" \
    "set -d PROP;PARAM: matches a value inside a comma list"
check_in "$(cat "$cals/Default/tag.ics")" "X-TAG;TYPE=home:h" \
    "set -d PROP;PARAM: the other line kept"
saved=$(cat "$cals/Default/tag.ics")
cal set tag-1 -d X-NONE
check_in "$err" "matched nothing" "set -d matching nothing: said so"
check_not_in "$(verbs)" "PUT" "set -d matching nothing, alone: nothing stored"
check_eq "$(cat "$cals/Default/tag.ics")" "$saved" \
    "set -d matching nothing, alone: the event unchanged"

event "$cals/Default/weekly.ics" weekly-1 Weekly \
    :20261102T090000Z :20261102T100000Z 'RRULE:FREQ=WEEKLY;COUNT=5' \
    EXDATE:20261109T090000Z
saved=$(cat "$cals/Default/weekly.ics")
cal set weekly-1 --start '2026-11-02 10:00'
check_rc 1 "set --start, a series with EXDATE: exit 1"
check_in "$err" "EXDATE" "set --start, a series with EXDATE: said so"
check_not_in "$(verbs)" "PUT" "set --start, a series with EXDATE: nothing stored"
check_eq "$(cat "$cals/Default/weekly.ics")" "$saved" \
    "set --start, a series with EXDATE: the event unchanged"
cal set weekly-1 -d EXDATE --start '2026-11-02 10:00'
check_rc 0 "set -d EXDATE --start: the dates removed first, then moved"
check_in "$(cat "$cals/Default/weekly.ics")" "DTSTART;TZID=UTC:20261102T100000" \
    "set -d EXDATE --start: moved"

# The local zone is named by reference when TZ leads to a file of
# zoneinfo; any other is written in UTC, the same instant, and never
# into a recurring event.  TZ is exported: an assignment before a
# function does not reach its commands under every sh.
zi=/usr/share/zoneinfo
# zone_add TZ — add -n an event at 12:00 on 2026-11-13 under TZ.
zone_add() {
    export TZ="$1"
    cal -n add -S Zone --start '2026-11-13 12:00'
    export TZ=UTC
}
zone_add :UTC
check_in "$out" "DTSTART;TZID=UTC:20261113T120000" "TZ=:UTC: TZID=UTC"
if [ -f "$zi/Europe/Paris" ]; then
    zone_add "$zi/Europe/Paris"
    check_in "$out" "DTSTART;TZID=Europe/Paris:20261113T120000" \
        "TZ, a path into zoneinfo: the zone's name"
    cp -- "$zi/Europe/Paris" "$tmp/paris"
    zone_add "$tmp/paris"
    check_in "$out" "DTSTART:20261113T110000Z" \
        "TZ, a zone file elsewhere: UTC, the same instant"
    check_not_in "$out" "TZID=" "TZ, a zone file elsewhere: no TZID"
else
    pass "skipped: no $zi/Europe/Paris here"
fi
if [ -f "$zi/posix/Europe/Paris" ]; then
    zone_add posix/Europe/Paris
    check_in "$out" "DTSTART;TZID=Europe/Paris:20261113T120000" \
        "TZ=posix/NAME: the zone NAME"
else
    pass "skipped: no $zi/posix/Europe/Paris here"
fi
zone_add :/etc/localtime
check_not_in "$out" "TZID=/" "TZ=:/etc/localtime: no path as the TZID"
posix='CET-1CEST,M3.5.0,M10.5.0/3'
zone_add "$posix"
check_in "$out" "DTSTART:20261113T110000Z" \
    "TZ, a POSIX rule: UTC, the same instant"
check_not_in "$out" "TZID=" "TZ, a POSIX rule: no TZID"
saved=$(cat "$cals/Default/weekly.ics")
export TZ="$posix"
cal set weekly-1 --start '2026-11-02 11:00'
export TZ=UTC
check_rc 1 "set --start, a series, a zone with no name: exit 1"
check_in "$err" "a recurring event needs one" \
    "set --start, a series, a zone with no name: said so"
check_not_in "$(verbs)" "PUT" \
    "set --start, a series, a zone with no name: nothing stored"
check_eq "$(cat "$cals/Default/weekly.ics")" "$saved" \
    "set --start, a series, a zone with no name: the event unchanged"
export TZ="$posix"
cal add -S Rec -s 'RRULE:FREQ=WEEKLY' --start '2026-11-25 12:00'
export TZ=UTC
check_rc 1 "add -s RRULE, a zone with no name: exit 1"
check_not_in "$(verbs)" "PUT" "add -s RRULE, a zone with no name: nothing stored"

for when in '2026-11-31 10:00' 'friday 10:00' '24:00' '2026-11-20 9:60' \
    'tomorrow 9:30 extra'; do
    cal add -S Bad --start "$when"
    check_rc 2 "add --start '$when': exit 2"
    check_in "$err" "invalid" "add --start '$when': said invalid"
    check_not_in "$(verbs)" "PUT" "add --start '$when': nothing stored"
done

event "$cals/Default/board.ics" board-1 "Meeting B" \
    :20261120T130000Z :20261120T140000Z CATEGORIES:Work CATEGORIES:Board
# shellcheck disable=SC2086
cal $nov list '^board$'
check_in "$out" "board-1" "list REGEX: matches a second CATEGORIES line"

{
    printf 'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nUID:dur-1\r\n'
    printf 'SUMMARY:Dur\r\nDTSTART:20261122T090000Z\r\nDURATION:PT2H\r\n'
    printf 'CATEGORIES:Research\\, Development,Ops\r\n'
    printf 'END:VEVENT\r\nEND:VCALENDAR\r\n'
} > "$cals/Default/dur.ics"
# shellcheck disable=SC2086
cal $nov list '^dur$'
check_eq "$out" "2026-11-22 09:00-11:00	Dur	dur-1" \
    "list: an event with a DURATION shows its end"
# shellcheck disable=SC2086
cal $nov -j list '^dur$'
# shellcheck disable=SC2016  # Ruby, not shell
check_eq "$(printf '%s' "$out" | ruby -rjson -e \
    'puts JSON.parse($stdin.read).first["categories"].join("|")')" \
    "Research, Development|Ops" \
    "-j list: categories split on unescaped commas only"

event "$cals/Default/move.ics" move-1 Move \
    :20261121T090000Z :20261121T100000Z SEQUENCE:0
cat > "$tmp/ed-move" <<'EOF'
#!/bin/sh
awk '{ sub(/^DTSTART:20261121T090000Z/, "DTSTART:20261121T110000Z")
       sub(/^DTEND:20261121T100000Z/, "DTEND:20261121T120000Z"); print }' \
    "$1" > "$1.new" && mv -f -- "$1.new" "$1"
EOF
EDITOR="sh $tmp/ed-move" cal edit move-1
check_rc 0 "edit, a new time: succeeds"
check_in "$(cat "$cals/Default/move.ics")" "SEQUENCE:1" \
    "edit, a new time: SEQUENCE raised"
cat > "$tmp/ed-title" <<'EOF'
#!/bin/sh
awk '{ sub(/^SUMMARY:Move/, "SUMMARY:Moved"); print }' "$1" \
    > "$1.new" && mv -f -- "$1.new" "$1"
EOF
EDITOR="sh $tmp/ed-title" cal edit move-1
check_in "$(cat "$cals/Default/move.ics")" "SEQUENCE:1" \
    "edit, the same time: SEQUENCE left alone"

cal add -S Fresh --start '2026-11-23 12:00'
check_in "$(cat "$(grep -l '^SUMMARY:Fresh' "$cals/Default"/*.ics)")" \
    "SEQUENCE:0" "add: a new event's SEQUENCE is 0"

mkdir -p "$cals/Other"
printf 'kind=calendar\ndisplayname=Other\n' > "$cals/Other/.props"
event "$cals/Other/other.ics" other-1 Elsewhere \
    :20261124T090000Z :20261124T100000Z
# shellcheck disable=SC2086
cal $nov -A list elsewhere
check_eq "$out" "Other	2026-11-24 09:00-10:00	Elsewhere	other-1" \
    "-A list: a calendar naming no components holds them all"
rm -rf -- "$cals/Other"

{
    printf 'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nUID:l-1\r\n'
    printf 'SUMMARY:Caf\351\r\nDTSTART:20261110T090000Z\r\n'
    printf 'END:VEVENT\r\nEND:VCALENDAR\r\n'
} > "$tmp/latin1.ics"
cal import "$tmp/latin1.ics"
check_rc 1 "import, a file not in UTF-8: exit 1"
check_in "$err" "$tmp/latin1.ics: not UTF-8" \
    "import, a file not in UTF-8: the file named"
check_not_in "$(verbs)" "PUT" "import, a file not in UTF-8: nothing stored"

# An edit that moves a modified occurrence raises its SEQUENCE and
# stamps it, as for the event itself; the event, its times kept, keeps
# its SEQUENCE.
{
    printf 'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nUID:ser-1\r\n'
    printf 'SUMMARY:Series\r\nDTSTART:20261102T090000Z\r\n'
    printf 'DTEND:20261102T100000Z\r\nRRULE:FREQ=WEEKLY\r\nSEQUENCE:0\r\n'
    printf 'END:VEVENT\r\nBEGIN:VEVENT\r\nUID:ser-1\r\nSUMMARY:Series\r\n'
    printf 'RECURRENCE-ID:20261109T090000Z\r\nDTSTART:20261109T090000Z\r\n'
    printf 'DTEND:20261109T100000Z\r\nSEQUENCE:0\r\n'
    printf 'DTSTAMP:20260101T000000Z\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n'
} > "$cals/Default/ser.ics"
cat > "$tmp/ed-override" <<'EOF'
#!/bin/sh
awk '{ sub(/^DTSTART:20261109T090000Z/, "DTSTART:20261109T110000Z")
       sub(/^DTEND:20261109T100000Z/, "DTEND:20261109T120000Z"); print }' \
    "$1" > "$1.new" && mv -f -- "$1.new" "$1"
EOF
EDITOR="sh $tmp/ed-override" cal edit ser-1
check_rc 0 "edit, an override moved: succeeds"
override=$(sed -n '/^RECURRENCE-ID/,/^END:VEVENT/p' "$cals/Default/ser.ics")
check_in "$override" "SEQUENCE:1" "edit, an override moved: its SEQUENCE raised"
check_not_in "$override" "DTSTAMP:20260101T000000Z" \
    "edit, an override moved: its DTSTAMP renewed"
check_in "$(sed -n '1,/^END:VEVENT/p' "$cals/Default/ser.ics")" "SEQUENCE:0" \
    "edit, an override moved: the event's SEQUENCE kept"

# An empty EDITOR is unset, as for a shell: vi edits.
mkdir -p "$tmp/vibin"
cat > "$tmp/vibin/vi" <<'EOF'
#!/bin/sh
awk '{ sub(/^LOCATION:New/, "LOCATION:Vi"); print }' "$1" \
    > "$1.new" && mv -f -- "$1.new" "$1"
EOF
chmod +x "$tmp/vibin/vi"
export EDITOR='' PATH="$tmp/vibin:$PATH"
cal edit loc-1
export EDITOR=false PATH="${PATH#"$tmp/vibin:"}"
check_rc 0 "edit, an empty EDITOR: succeeds"
check_in "$(cat "$cals/Default/loc.ics")" "LOCATION:Vi" \
    "edit, an empty EDITOR: vi edits, as when unset"

# An event with neither end nor duration has no length (RFC 5545): one
# moved by its start alone is left without; a new one lasts an hour.
# noend FILE UID DTSTART — a VEVENT with no DTEND and no DURATION.
noend() {
    printf '%s\r\n' BEGIN:VCALENDAR VERSION:2.0 BEGIN:VEVENT "UID:$2" \
        "SUMMARY:$2" "DTSTART$3" END:VEVENT END:VCALENDAR > "$1"
}
noend "$cals/Default/point.ics" point-1 :20261110T090000Z
cal set point-1 --start '2026-11-10 11:00'
check_rc 0 "set --start, an event with no end: succeeds"
check_in "$(cat "$cals/Default/point.ics")" "DTSTART;TZID=UTC:20261110T110000" \
    "set --start, an event with no end: moved"
check_not_in "$(cat "$cals/Default/point.ics")" "DTEND" \
    "set --start, an event with no end: no DTEND given"
check_not_in "$(cat "$cals/Default/point.ics")" "DURATION" \
    "set --start, an event with no end: no DURATION given"
noend "$cals/Default/pday.ics" pday-1 ';VALUE=DATE:20261110'
cal set pday-1 --start 2026-11-12
check_in "$(cat "$cals/Default/pday.ics")" "DTSTART;VALUE=DATE:20261112" \
    "set --start, a day with no end: moved"
check_not_in "$(cat "$cals/Default/pday.ics")" "DTEND" \
    "set --start, a day with no end: no DTEND given"
check_not_in "$(cat "$cals/Default/pday.ics")" "DURATION" \
    "set --start, a day with no end: no DURATION given"
noend "$cals/Default/point.ics" point-1 :20261110T090000Z
cal set point-1 --start '2026-11-10 11:00' --duration 30
check_in "$(cat "$cals/Default/point.ics")" "DTEND;TZID=UTC:20261110T113000" \
    "set --start --duration, an event with no end: the end given"
event "$cals/Default/three.ics" three-1 Three \
    :20261110T090000Z :20261110T094500Z
cal set three-1 --start '2026-11-10 11:00'
check_in "$(cat "$cals/Default/three.ics")" "DTEND;TZID=UTC:20261110T114500" \
    "set --start, an event with an end: its 45 minutes kept"
cal add -S Hour --start '2026-11-26 12:00'
check_in "$(cat "$(grep -l '^SUMMARY:Hour' "$cals/Default"/*.ics)")" \
    "DTEND;TZID=UTC:20261126T130000" "add --start alone: an hour long"

# Times around a change of clocks, and floating times (no zone: the
# wall clock wherever read), in Europe/Paris.
# dtend FILE — the DTEND line of FILE, its name left out.
dtend() {
    sed -n 's/^DTEND\(.*\)\r$/\1/p' "$1"
}
if [ -f "$zi/Europe/Paris" ]; then
    export TZ=Europe/Paris
    event "$cals/Default/float.ics" float-1 Floating \
        :20261113T090000 :20261113T100000
    cal set float-1 --duration 30m
    check_eq "$(dtend "$cals/Default/float.ics")" ":20261113T093000" \
        "set --duration, a floating start: the end floating too"
    cal set float-1 --end '2026-11-13 10:15'
    check_eq "$(dtend "$cals/Default/float.ics")" ":20261113T101500" \
        "set --end, a floating start: the end floating too"

    {
        printf 'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\n'
        printf 'UID:dst-1\r\nSUMMARY:Retreat\r\n'
        printf 'DTSTART;TZID=Europe/Paris:20261024T100000\r\n'
        printf 'DURATION:P1D\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n'
    } > "$cals/Default/dst.ics"
    cal -f 2026-10-24 -t 2026-10-26 list '^retreat$'
    check_eq "$out" "2026-10-24 10:00..2026-10-25 10:00	Retreat	dst-1" \
        "list, DURATION:P1D across a change of clocks: a calendar day"
    cal set dst-1 --start '2026-10-24 11:00'
    check_eq "$(dtend "$cals/Default/dst.ics")" \
        ";TZID=Europe/Paris:20261025T110000" \
        "set --start, DURATION:P1D across a change of clocks: a calendar day"

    cal add -S Gap --start '2026-03-29 02:30'
    check_rc 2 "add --start, a time the clocks skip: exit 2"
    check_in "$err" "no such local time" \
        "add --start, a time the clocks skip: said so"
    check_not_in "$(verbs)" "PUT" "add --start, a time the clocks skip: nothing stored"
    export TZ=UTC
else
    pass "skipped: no $zi/Europe/Paris here"
fi

# --- credentials -----------------------------------------------------------

printf 'machine 127.0.0.1 login netrc@example.org password fromfile\n' \
    > "$HOME/.authinfo"
: > "$dav_log"
run caldav -U "$url" calendars
check_rc 0 "an authinfo entry: succeeds"
check_in "$(cat "$dav_log")" "user=netrc@example.org" \
    "an authinfo entry: the login of the URL's host"
export CALDAV_USER=env@example.org CALDAV_PASSWORD=envpw
: > "$dav_log"
run caldav -U "$url" calendars
check_in "$(cat "$dav_log")" "user=env@example.org" \
    "CALDAV_USER: before the authinfo entry"
unset CALDAV_USER CALDAV_PASSWORD
rm -f -- "$HOME/.authinfo"
run caldav -U "$url" calendars < /dev/null
check_rc 1 "no user anywhere: exit 1"
check_in "$err" "no user given" "no user anywhere: said so"
printf 'machine mail.example.org login other@example.org password x\n' \
    > "$HOME/.authinfo"
: > "$dav_log"
run caldav -U "$url" calendars < /dev/null
check_rc 1 "an entry for another host only: exit 1"
check_in "$err" "an entry for 127.0.0.1 in" \
    "an entry for another host only: the host looked for named"
check_eq "$(cat "$dav_log")" "" "an entry for another host only: nothing asked"
run caldav calendars < /dev/null
check_rc 1 "no -U and no user: exit 1"
check_in "$err" "no user given (--user, CALDAV_USER or EMAIL), and no --url" \
    "no -U and no user: said so, before looking up any server"
rm -f -- "$HOME/.authinfo"

# netrc(5): the default entry serves a host no machine entry names, and
# a macdef's body runs to the next blank line.
printf 'machine mail.example.org login a@example.org password x\n%s\n' \
    'default login anonymous password me@' > "$HOME/.netrc"
run caldav -u "$user" -p secret -U "$url" calendars
check_rc 0 "a netrc default entry, -u and -p given: succeeds"
printf 'default login dflt@example.org password fromdefault\n' \
    > "$HOME/.netrc"
: > "$dav_log"
run caldav -U "$url" calendars
check_in "$(cat "$dav_log")" "user=dflt@example.org" \
    "a netrc default entry: the fallback for a host no entry names"
printf 'default login dflt@example.org password x\n%s\n' \
    'machine 127.0.0.1 login netrc@example.org password fromfile' \
    > "$HOME/.netrc"
: > "$dav_log"
run caldav -U "$url" calendars
check_in "$(cat "$dav_log")" "user=netrc@example.org" \
    "a netrc default entry: after the host's machine entry"
printf 'macdef init\nmachine 127.0.0.1 login macro@example.org\n\n%s\n' \
    'machine 127.0.0.1 login netrc@example.org password fromfile' \
    > "$HOME/.netrc"
: > "$dav_log"
run caldav -U "$url" calendars
check_in "$(cat "$dav_log")" "user=netrc@example.org" \
    "a netrc macdef: its body skipped, up to the blank line"
# A double-quoted word may hold spaces; \" is a quote and \\ a backslash.
printf '%s\n' \
    'machine 127.0.0.1 login netrc@example.org password "a b\"c\\d"' \
    > "$HOME/.netrc"
: > "$dav_log"
run caldav -U "$url" calendars
check_rc 0 "a netrc quoted password: succeeds"
check_in "$(cat "$dav_log")" 'password=a b"c\d' \
    "a netrc quoted password: spaces, a quote and a backslash kept"
# Text right after a closing quote is the next word, as auth-source has it.
printf '%s\n' \
    'machine 127.0.0.1 login "netrc@example.org"password "x y"' \
    > "$HOME/.netrc"
: > "$dav_log"
run caldav -U "$url" calendars
check_rc 0 "a netrc word after a closing quote: succeeds"
check_in "$(cat "$dav_log")" "user=netrc@example.org " \
    "a netrc word after a closing quote: the quoted login"
check_in "$(cat "$dav_log")" "password=x y" \
    "a netrc word after a closing quote: the next word, the password"
printf '%s\n' \
    'machine 127.0.0.1 login netrc@example.org password "never shown' \
    > "$HOME/.netrc"
: > "$dav_log"
run caldav -U "$url" calendars
check_rc 1 "a netrc unterminated quote: exit 1"
check_in "$err" "$HOME/.netrc: unterminated double quote" \
    "a netrc unterminated quote: the file named"
check_not_in "$err" "never shown" \
    "a netrc unterminated quote: the line not echoed"
check_eq "$(cat "$dav_log")" "" "a netrc unterminated quote: nothing asked"
rm -f -- "$HOME/.netrc"

# $EMAIL: after CALDAV_USER and the entry's login, before nothing else.
export EMAIL=mail@example.org CALDAV_PASSWORD=envpw
: > "$dav_log"
run caldav -U "$url" calendars
check_rc 0 "EMAIL: succeeds"
check_in "$(cat "$dav_log")" "user=mail@example.org" \
    "EMAIL: the user when nothing else names one"
printf 'machine 127.0.0.1 login netrc@example.org password fromfile\n' \
    > "$HOME/.authinfo"
: > "$dav_log"
run caldav -U "$url" calendars
check_in "$(cat "$dav_log")" "user=netrc@example.org" \
    "EMAIL: after the login of the URL host's entry"
rm -f -- "$HOME/.authinfo"
export CALDAV_USER=env@example.org
: > "$dav_log"
run caldav -U "$url" calendars
check_in "$(cat "$dav_log")" "user=env@example.org" "EMAIL: after CALDAV_USER"
export CALDAV_USER=
: > "$dav_log"
run caldav -U "$url" calendars
check_in "$(cat "$dav_log")" "user=mail@example.org" \
    "an empty CALDAV_USER: as if unset, EMAIL the user"
unset CALDAV_USER
export EMAIL=nodomain
run caldav calendars < /dev/null
check_rc 1 "EMAIL, no -U: the server looked up from it"
check_in "$err" "user has no domain" \
    "EMAIL, no -U: its domain is where the server is looked for"
export EMAIL=
run caldav calendars < /dev/null
check_in "$err" "no user given" "an empty EMAIL: no user"
unset EMAIL CALDAV_PASSWORD

run caldav -u "$user" -p secret -U "http://127.0.0.1:1/x/Default/" calendars
check_rc 1 "nothing listening: exit 1"

# --- refusals --------------------------------------------------------------

for args in '' 'bogus' '--nope list' '-N 0 list' 'add' 'add -S x' \
    'show' 'import'; do
    # shellcheck disable=SC2086  # each case is a word list
    cal $args
    check_rc 2 "refuses [$args] as a usage error"
    check_not_in "$(verbs)" "PUT" "refuses [$args]: nothing stored"
done
run caldav -h
check_rc 0 "-h: exit 0"
check_in "$out" "Usage: caldav" "-h: the usage"

finish
