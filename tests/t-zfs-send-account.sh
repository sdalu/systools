#!/bin/sh
# zfs-send-account: the account made on FreeBSD and on Linux (the exact
# pw and useradd calls), a second run changing nothing, authorized_keys
# made exactly the keys given (added, updated, removed, reordered), the
# modes, the permissions delegated for each -p, a change of -p, a
# dataset dropped, a permission beyond them named and kept, -n on each
# change, and every refusal, each leaving no account, no file and no zfs
# allow behind.
# shellcheck source=tests/lib.sh
. "$(dirname -- "$0")/lib.sh"

export ZFS_STATE="$tmp/pool" ZFS_LOG="$tmp/zfs.log" \
    FAKE_PASSWD="$tmp/passwd" FAKE_ROOT="$tmp/root" PW_LOG="$tmp/pw.log" \
    USERADD_LOG="$tmp/useradd.log" CHOWN_LOG="$tmp/chown.log" ID_U=0 \
    FAKE_UNAME=FreeBSD

key=$tmp/key.pub
blob=AAAAC3NzaC1lZDI1NTE5AAAAIKey1
printf 'ssh-ed25519 %s backup@vault\n' "$blob" > "$key"
home=$FAKE_ROOT/var/db/zfs-send
keys=$home/.ssh/authorized_keys

# fresh — a pool tank, tank/a and tank/b, no account, no delegation,
# empty logs.
fresh() {
    printf 'tank\ntank/a\ntank/b\n' > "$ZFS_STATE"
    : > "$ZFS_STATE.allow"
    : > "$FAKE_PASSWD"
    rm -rf -- "$FAKE_ROOT"
    mkdir -p -- "$FAKE_ROOT"
    : > "$ZFS_LOG"
    : > "$PW_LOG"
    : > "$USERADD_LOG"
    : > "$CHOWN_LOG"
}
# logs_reset — the logs emptied, the state kept.
logs_reset() {
    : > "$ZFS_LOG"
    : > "$PW_LOG"
    : > "$USERADD_LOG"
    : > "$CHOWN_LOG"
}
# mode PATH — its permissions as ls -ld shows them.
mode() {
    # shellcheck disable=SC2012  # the mode column of a path the test made
    ls -ld -- "$1" | cut -c 1-10
}
# untouched NAME — no account made, nothing under the root, no zfs allow.
untouched() {
    if [ ! -s "$PW_LOG" ] && [ ! -s "$USERADD_LOG" ] &&
        [ ! -s "$FAKE_PASSWD" ] && [ ! -s "$ZFS_LOG" ] &&
        [ -z "$(ls -A -- "$FAKE_ROOT")" ]; then
        pass "$1: nothing touched"
    else
        fail "$1: nothing touched" "pw: $(cat "$PW_LOG")" \
            "useradd: $(cat "$USERADD_LOG")" "zfs: $(cat "$ZFS_LOG")" \
            "root: $(ls -A -- "$FAKE_ROOT")"
    fi
}

# --- creation on FreeBSD
fresh
run zfs-send-account -f 192.168.200.5 -k "$key" tank/a tank/b
check_rc 0 "FreeBSD: succeeds"
check_eq "$(cat "$PW_LOG")" \
    "useradd -n zfs-send -c ZFS send for replication -d /var/db/zfs-send -m -M 700 -s /bin/sh -w no" \
    "FreeBSD: the account is made by pw useradd, no password, home 700"
check_eq "$(cat "$USERADD_LOG")" "" "FreeBSD: useradd is not called"
check_eq "$(cat "$keys")" \
    "restrict,from=\"192.168.200.5\" ssh-ed25519 $blob backup@vault" \
    "FreeBSD: the key is installed restricted to the puller"
check_eq "$(mode "$home/.ssh")" drwx------ "FreeBSD: .ssh is mode 700"
check_eq "$(mode "$keys")" -rw------- "FreeBSD: authorized_keys is mode 600"
check_eq "$(cat "$ZFS_LOG")" \
    "allow -u zfs-send send,hold,release,bookmark tank/a
allow -u zfs-send send,hold,release,bookmark tank/b" \
    "FreeBSD: send, hold, release and bookmark on each dataset, no more"
check_in "$out" "create account zfs-send" "FreeBSD: the creation is said"
check_not_in "$out" "nothing to change" "FreeBSD: a run that changed says so"

# --- the same again
logs_reset
cp -- "$keys" "$tmp/keys.before"
run zfs-send-account -f 192.168.200.5 -k "$key" tank/a tank/b
check_rc 0 "second run: succeeds"
check_eq "$out" "zfs-send-account: nothing to change" \
    "second run: says there is nothing to change, and nothing else"
check_eq "$(cat "$PW_LOG")$(cat "$ZFS_LOG")$(cat "$CHOWN_LOG")" "" \
    "second run: no pw, no zfs allow, no chown"
check_eq "$(cat "$keys")" "$(cat "$tmp/keys.before")" \
    "second run: authorized_keys is unchanged"

# --- from= changes: the line is replaced, not added
logs_reset
run zfs-send-account -f 10.0.0.5,fd00::5 -k "$key" tank/a tank/b
check_rc 0 "new from: succeeds"
check_eq "$(cat "$keys")" \
    "restrict,from=\"10.0.0.5,fd00::5\" ssh-ed25519 $blob backup@vault" \
    "new from: the key's line is replaced"
check_in "$out" "update key ssh-ed25519 backup@vault" \
    "new from: the update is said, by type and comment"
check_eq "$(cat "$ZFS_LOG")" "" "new from: nothing delegated again"

# --- creation on Linux
fresh
export FAKE_UNAME=Linux
run zfs-send-account -f 192.168.200.5 -k "$key" tank/a
check_rc 0 "Linux: succeeds"
check_eq "$(cat "$USERADD_LOG")" \
    "--system --comment ZFS send for replication --home-dir /var/lib/zfs-send --create-home --shell /bin/sh zfs-send" \
    "Linux: the account is made by useradd --system"
check_eq "$(cat "$PW_LOG")" "" "Linux: pw is not called"
check_eq "$(mode "$FAKE_ROOT/var/lib/zfs-send")" drwx------ \
    "Linux: the home useradd made is made mode 700"
check_eq "$(cat "$FAKE_ROOT/var/lib/zfs-send/.ssh/authorized_keys")" \
    "restrict,from=\"192.168.200.5\" ssh-ed25519 $blob backup@vault" \
    "Linux: the key is installed"
export FAKE_UNAME=FreeBSD

# --- an existing account: not modified, other lines kept
fresh
mkdir -p -- "$FAKE_ROOT/home/zs/.ssh"
chmod 700 "$FAKE_ROOT/home/zs" "$FAKE_ROOT/home/zs/.ssh"
# The uid and gid its files get here: a new file's group is its
# directory's on BSD.
# shellcheck disable=SC2012  # the owner fields of a path made here
ids=$(ls -ldn -- "$FAKE_ROOT/home/zs" | awk '{ print $3 ":" $4 }')
printf 'zfs-send:*:%s:old:%s:/bin/sh\n' "$ids" "$FAKE_ROOT/home/zs" \
    > "$FAKE_PASSWD"
cp -- "$FAKE_PASSWD" "$tmp/passwd.before"
xkeys=$FAKE_ROOT/home/zs/.ssh/authorized_keys
printf '%s\n' "ssh-ed25519 AAAAother first@one" \
    "from=\"1.2.3.4\" ssh-ed25519 $blob old@vault" \
    "ssh-rsa AAAAthird third@three" > "$xkeys"
chmod 644 "$xkeys"
run zfs-send-account -f 192.168.200.5 -k "$key" tank/a
check_rc 0 "existing account: succeeds"
check_eq "$(cat "$PW_LOG")$(cat "$USERADD_LOG")" "" \
    "existing account: not made again"
check_eq "$(cat "$FAKE_PASSWD")" "$(cat "$tmp/passwd.before")" \
    "existing account: not modified"
check_eq "$(cat "$xkeys")" \
    "restrict,from=\"192.168.200.5\" ssh-ed25519 $blob backup@vault" \
    "existing account: authorized_keys holds the keys given, no other"
check_in "$out" "remove key ssh-ed25519 first@one" \
    "existing account: a key not given is said removed"
check_in "$out" "remove key ssh-rsa third@three" \
    "existing account: each key not given is said removed"
check_not_in "$out" "AAAA" "existing account: no base64 is printed"
check_eq "$(mode "$xkeys")" -rw------- \
    "existing account: authorized_keys made mode 600"

# --- a file owned by another than the user is given to it
fresh
mkdir -p -- "$FAKE_ROOT/home/zs/.ssh"
chmod 700 "$FAKE_ROOT/home/zs" "$FAKE_ROOT/home/zs/.ssh"
printf 'zfs-send:*:4242:4242:old:%s:/bin/sh\n' "$FAKE_ROOT/home/zs" \
    > "$FAKE_PASSWD"
run zfs-send-account -f 192.168.200.5 -k "$key" tank/a
check_rc 0 "ownership: succeeds"
check_in "$(cat "$CHOWN_LOG")" "-- 4242:4242 $FAKE_ROOT/home/zs/.ssh" \
    "ownership: .ssh is given to the user"
check_in "$(cat "$CHOWN_LOG")" "-- 4242:4242 $FAKE_ROOT/home/zs/.ssh/authorized_keys." \
    "ownership: the new authorized_keys is the user's before it is renamed"

# --- -p: a value the local zfs knows, as its `zfs allow` table says:
# OpenZFS 2.4.2's, recorded, has no send:encrypted; the other table
# lists it.
for table in 2.4.2 send-encrypted; do
    export ZFS_ALLOW_USAGE="$top/tests/data/zfs-allow-usage-$table.txt"
    for p in send send:raw; do
        fresh
        run zfs-send-account -p "$p" -f 192.168.200.5 -k "$key" tank/a
        check_rc 0 "-p $p, table $table: succeeds"
        check_eq "$(cat "$ZFS_LOG")" \
            "allow -u zfs-send $p,hold,release,bookmark tank/a" \
            "-p $p, table $table: delegated with hold, release and bookmark"
    done
done
export ZFS_ALLOW_USAGE="$top/tests/data/zfs-allow-usage-send-encrypted.txt"
fresh
run zfs-send-account -p send:encrypted -f 192.168.200.5 -k "$key" tank/a
check_rc 0 "-p send:encrypted, known: succeeds"
check_eq "$(cat "$ZFS_LOG")" \
    "allow -u zfs-send send:encrypted,hold,release,bookmark tank/a" \
    "-p send:encrypted, known: delegated with hold, release and bookmark"
export ZFS_ALLOW_USAGE="$top/tests/data/zfs-allow-usage-2.4.2.txt"
fresh
run zfs-send-account -p send:encrypted -f 192.168.200.5 -k "$key" tank/a
check_rc 2 "-p send:encrypted, unknown to this zfs: a usage error"
check_in "$err" "this zfs does not know the permission send:encrypted" \
    "-p send:encrypted, unknown to this zfs: says why"
untouched "-p send:encrypted, unknown to this zfs"
unset ZFS_ALLOW_USAGE

# --- a delegation partly there is completed; another is named, kept
fresh
printf 'tank/a\tld\tuser\tzfs-send\tsend,snapshot\n' > "$ZFS_STATE.allow"
run zfs-send-account -f 192.168.200.5 -k "$key" tank/a
check_rc 0 "other permission: succeeds"
check_eq "$(cat "$ZFS_LOG")" \
    "allow -u zfs-send send,hold,release,bookmark tank/a" \
    "partial delegation: completed"
check_in "$err" "also holds snapshot on tank/a" \
    "other permission: named on stderr"
check_not_in "$(cat "$ZFS_LOG")" "unallow" "other permission: not removed"

# A grant held only locally, not for the descendants, is not the grant.
fresh
printf 'tank/a\tl\tuser\tzfs-send\tbookmark,hold,release,send\n' \
    > "$ZFS_STATE.allow"
run zfs-send-account -f 192.168.200.5 -k "$key" tank/a
check_eq "$(cat "$ZFS_LOG")" \
    "allow -u zfs-send send,hold,release,bookmark tank/a" \
    "local-only delegation: granted for the descendants too"

# --- -n
fresh
run zfs-send-account -n -f 192.168.200.5 -k "$key" tank/a
check_rc 0 "-n: succeeds"
check_in "$out" "would create account zfs-send" "-n: says the account"
check_in "$out" \
    "would add key ssh-ed25519 backup@vault in /var/db/zfs-send/.ssh/authorized_keys" \
    "-n: says the key"
check_in "$out" "would allow zfs-send send,hold,release,bookmark on tank/a" \
    "-n: says the delegation"
untouched "-n"

# --- the run states the whole state
key2=$tmp/key2.pub
blob2=AAAAB3NzaC1yc2EAAAADKey2
printf 'ssh-rsa %s second@vault\n' "$blob2" > "$key2"
line1="restrict,from=\"192.168.200.5\" ssh-ed25519 $blob backup@vault"
line2="restrict,from=\"192.168.200.5\" ssh-rsa $blob2 second@vault"
# again NAME ARG... — a second run of the same arguments changes nothing.
again() {
    name=$1
    shift
    logs_reset
    cp -- "$keys" "$tmp/keys.before"
    run zfs-send-account "$@"
    check_eq "$out" "zfs-send-account: nothing to change" \
        "$name: a second run has nothing to change"
    check_eq "$(cat "$ZFS_LOG")$(cat "$CHOWN_LOG")" "" \
        "$name: a second run calls no zfs allow or unallow, no chown"
    check_eq "$(cat "$keys")" "$(cat "$tmp/keys.before")" \
        "$name: a second run leaves authorized_keys as it is"
}
# dry NAME ARG... — under -n, the run says WOULD and changes nothing.
dry() {
    name=$1
    shift
    logs_reset
    cp -- "$keys" "$tmp/keys.before"
    cp -- "$ZFS_STATE.allow" "$tmp/allow.before"
    run zfs-send-account -n "$@"
    check_in "$out" "would " "$name -n: says what it would do"
    check_eq "$(cat "$ZFS_LOG")$(cat "$CHOWN_LOG")" "" \
        "$name -n: no zfs allow or unallow, no chown"
    check_eq "$(cat "$keys")" "$(cat "$tmp/keys.before")" \
        "$name -n: authorized_keys unchanged"
    check_eq "$(cat "$ZFS_STATE.allow")" "$(cat "$tmp/allow.before")" \
        "$name -n: the delegations unchanged"
}

# Two keys, in the order given.
fresh
run zfs-send-account -f 192.168.200.5 -k "$key" -k "$key2" tank/a
check_rc 0 "two keys: succeeds"
check_eq "$(cat "$keys")" "$line1
$line2" "two keys: both installed, in the order given"
again "two keys" -f 192.168.200.5 -k "$key" -k "$key2" tank/a

# The order changed: the file follows it.
dry "reorder" -f 192.168.200.5 -k "$key2" -k "$key" tank/a
logs_reset
run zfs-send-account -f 192.168.200.5 -k "$key2" -k "$key" tank/a
check_eq "$(cat "$keys")" "$line2
$line1" "reorder: the file follows the order given"
check_in "$out" "in the given order" "reorder: the rewrite is said"
again "reorder" -f 192.168.200.5 -k "$key2" -k "$key" tank/a

# from= changed: every line rewritten.
dry "from" -f 10.0.0.5 -k "$key2" -k "$key" tank/a
check_in "$out" "would update key ssh-rsa second@vault" \
    "from -n: each update is said"
logs_reset
run zfs-send-account -f 10.0.0.5 -k "$key2" -k "$key" tank/a
check_eq "$(cat "$keys")" \
    "restrict,from=\"10.0.0.5\" ssh-rsa $blob2 second@vault
restrict,from=\"10.0.0.5\" ssh-ed25519 $blob backup@vault" \
    "from: every key's line takes the new from="
check_in "$out" "update key ssh-rsa second@vault" "from: the first update said"
check_in "$out" "update key ssh-ed25519 backup@vault" \
    "from: the second update said"
again "from" -f 10.0.0.5 -k "$key2" -k "$key" tank/a

# A key no longer given is removed; the other stays.
dry "key dropped" -f 10.0.0.5 -k "$key2" tank/a
check_in "$out" "would remove key ssh-ed25519 backup@vault" \
    "key dropped -n: the removal is said"
logs_reset
run zfs-send-account -f 10.0.0.5 -k "$key2" tank/a
check_eq "$(cat "$keys")" \
    "restrict,from=\"10.0.0.5\" ssh-rsa $blob2 second@vault" \
    "key dropped: its line is gone, the other kept"
check_in "$out" "remove key ssh-ed25519 backup@vault" \
    "key dropped: the removal is said by type and comment"
check_not_in "$out" "$blob" "key dropped: its base64 is not printed"
check_eq "$(mode "$keys")" -rw------- "key dropped: the file stays mode 600"
check_eq "$(mode "$home/.ssh")" drwx------ "key dropped: .ssh stays mode 700"
again "key dropped" -f 10.0.0.5 -k "$key2" tank/a

# The same key twice is refused.
fresh
cp -- "$key" "$tmp/same.pub"
run zfs-send-account -f 1.2.3.4 -k "$key" -k "$tmp/same.pub" tank/a
check_rc 1 "same key twice: refused"
untouched "same key twice"

# -p changed: the old send permission is taken back, the new granted.
fresh
run zfs-send-account -f 192.168.200.5 -k "$key" tank/a
dry "-p change" -p send:raw -f 192.168.200.5 -k "$key" tank/a
check_in "$out" "would unallow zfs-send send on tank/a" \
    "-p change -n: the unallow is said"
logs_reset
run zfs-send-account -p send:raw -f 192.168.200.5 -k "$key" tank/a
check_rc 0 "-p change: succeeds"
check_eq "$(cat "$ZFS_LOG")" "unallow -u zfs-send send tank/a
allow -u zfs-send send:raw,hold,release,bookmark tank/a" \
    "-p change: send taken back, send:raw granted, the rest kept"
check_eq "$(cat "$ZFS_STATE.allow")" \
    "tank/a	ld	user	zfs-send	bookmark,hold,release,send:raw" \
    "-p change: the user holds send:raw, hold, release and bookmark"
again "-p change" -p send:raw -f 192.168.200.5 -k "$key" tank/a

# A send:encrypted another run granted is taken back as well.
fresh
run zfs-send-account -f 192.168.200.5 -k "$key" tank/a
printf 'tank/a\tl\tuser\tzfs-send\tsend:encrypted\n' >> "$ZFS_STATE.allow"
logs_reset
run zfs-send-account -f 192.168.200.5 -k "$key" tank/a
check_eq "$(cat "$ZFS_LOG")" "unallow -u zfs-send send:encrypted tank/a" \
    "send:encrypted held: taken back when -p is send"

# A dataset dropped: the permissions this tool grants go, nothing else;
# a descendant that only inherits is left alone.
fresh
printf 'tank/a/c\n' >> "$ZFS_STATE"
run zfs-send-account -f 192.168.200.5 -k "$key" tank/a tank/b
printf 'tank/b\tld\tgroup\tstaff\tsnapshot\n' >> "$ZFS_STATE.allow"
printf 'tank/b\tl\tuser\tzfs-send\tdiff\n' >> "$ZFS_STATE.allow"
dry "dataset dropped" -f 192.168.200.5 -k "$key" tank/a
check_in "$out" "would unallow zfs-send send,hold,release,bookmark on tank/b" \
    "dataset dropped -n: the unallow is said"
logs_reset
run zfs-send-account -f 192.168.200.5 -k "$key" tank/a
check_rc 0 "dataset dropped: succeeds"
check_eq "$(cat "$ZFS_LOG")" \
    "unallow -u zfs-send send,hold,release,bookmark tank/b" \
    "dataset dropped: exactly the four granted taken back, there only"
check_eq "$(grep '^tank/b' "$ZFS_STATE.allow")" \
    "tank/b	ld	group	staff	snapshot
tank/b	l	user	zfs-send	diff" \
    "dataset dropped: another grant on it is kept"
check_in "$err" "also holds diff on tank/b" \
    "dataset dropped: the user's other permission there is named"
check_eq "$(grep '^tank/a	' "$ZFS_STATE.allow")" \
    "tank/a	ld	user	zfs-send	bookmark,hold,release,send" \
    "dataset dropped: the dataset still given keeps its grant"
again "dataset dropped" -f 192.168.200.5 -k "$key" tank/a

# --- refusals
# refused NAME RC NEEDLE ARG... — the run exits RC, says NEEDLE on
# stderr, and touches nothing.
refused() {
    name=$1 want=$2 needle=$3
    shift 3
    fresh
    run zfs-send-account "$@"
    check_rc "$want" "$name: exit $want"
    check_in "$err" "$needle" "$name: says why"
    untouched "$name"
}

export ID_U=1000
refused "not root" 1 "must run as root" -f 1.2.3.4 -k "$key" tank/a
export ID_U=0
export FAKE_UNAME=Darwin
refused "other OS" 1 "not Darwin" -f 1.2.3.4 -k "$key" tank/a
export FAKE_UNAME=FreeBSD

refused "no -f" 2 "-f is required" -k "$key" tank/a
refused "empty -f" 2 "-f is required" -f '' -k "$key" tank/a
refused "quote in -f" 2 "no quotes" -f '1.2.3.4",command="sh' -k "$key" tank/a
refused "no -k" 2 "usage:" -f 1.2.3.4 tank/a
refused "no dataset" 2 "usage:" -f 1.2.3.4 -k "$key"
refused "bad -p" 2 "-p takes send" -p send:everything -f 1.2.3.4 -k "$key" \
    tank/a
refused "-p not delegable" 2 "-p takes send" -p destroy -f 1.2.3.4 -k "$key" \
    tank/a
refused "missing dataset" 1 "no dataset tank/gone" -f 1.2.3.4 -k "$key" \
    tank/a tank/gone

bad=$tmp/bad.key
printf '%s\n' '-----BEGIN OPENSSH PRIVATE KEY-----' 'b3BlbnNzaC1rZXktdjEAAAAA' \
    '-----END OPENSSH PRIVATE KEY-----' > "$bad"
refused "private key" 1 "private key" -f 1.2.3.4 -k "$bad" tank/a
printf 'ssh-ed25519 %s a\nssh-ed25519 AAAAtwo b\n' "$blob" > "$bad"
refused "two keys" 1 "exactly one key line" -f 1.2.3.4 -k "$bad" tank/a
printf 'restrict ssh-ed25519 %s a\n' "$blob" > "$bad"
refused "options" 1 "carries options" -f 1.2.3.4 -k "$bad" tank/a
printf 'ssh-foo %s a\n' "$blob" > "$bad"
refused "unknown type" 1 "unknown key type ssh-foo" -f 1.2.3.4 -k "$bad" tank/a
printf 'ssh-dss %s a\n' "$blob" > "$bad"
refused "ssh-dss" 1 "ssh-dss keys are refused" -f 1.2.3.4 -k "$bad" tank/a
refused "no key file" 1 "cannot read the key file" -f 1.2.3.4 \
    -k "$tmp/nowhere" tank/a

# A link in the user's home is not written through.
fresh
mkdir -p -- "$FAKE_ROOT/home/zs"
ln -s "$tmp/elsewhere" "$FAKE_ROOT/home/zs/.ssh"
printf 'zfs-send:*:1:1:old:%s:/bin/sh\n' "$FAKE_ROOT/home/zs" > "$FAKE_PASSWD"
run zfs-send-account -f 1.2.3.4 -k "$key" tank/a
check_rc 1 "linked .ssh: refused"
check_in "$err" "symbolic link" "linked .ssh: says why"
check_eq "$(cat "$ZFS_LOG")" "" "linked .ssh: nothing delegated"
if [ ! -e "$tmp/elsewhere" ]; then
    pass "linked .ssh: nothing written there"
else
    fail "linked .ssh: nothing written there"
fi

finish
