#!/bin/sh
# zfs-send-account: the account made on FreeBSD and on Linux (the exact
# pw and useradd calls), a second run changing nothing, authorized_keys
# made exactly the keys given (added, updated, removed, reordered), the
# modes, the permissions delegated for each -p, a change of -p, a
# dataset dropped, a permission beyond them named and kept, grants to
# everyone or the account's groups named and kept, permission sets
# granted to it named and kept, everything under the home done as the
# account (su, setpriv) and no chown, -n on each change, and every
# refusal (an account not this tool's, a link, a path at a new account's
# home, -f wildcards and /0), each leaving no account, no file and no
# zfs allow behind.
# shellcheck source=tests/lib.sh
. "$(dirname -- "$0")/lib.sh"

export ZFS_STATE="$tmp/pool" ZFS_LOG="$tmp/zfs.log" \
    FAKE_PASSWD="$tmp/passwd" FAKE_ROOT="$tmp/root" PW_LOG="$tmp/pw.log" \
    USERADD_LOG="$tmp/useradd.log" CHOWN_LOG="$tmp/chown.log" ID_U=0 \
    FAKE_UNAME=FreeBSD SU_RUN_LOG="$tmp/su.log" \
    SETPRIV_LOG="$tmp/setpriv.log" ID_GROUPS="zfs-send backup" \
    ID_GIDS="1001 1002"
# Kept across the whole file: no run may call chown.
: > "$CHOWN_LOG"

key=$tmp/key.pub
blob=AAAAC3NzaC1lZDI1NTE5AAAAIKey1
printf 'ssh-ed25519 %s backup@vault\n' "$blob" > "$key"
home=$FAKE_ROOT/var/db/zfs-send
keys=$home/.ssh/authorized_keys
nl=$(printf '\nx')
nl=${nl%x}
# The comment that marks an account as this tool's.
mark='ZFS send for replication'
# The uid and gid the files made here get, an account's that owns them:
# a new file's group is its directory's on BSD.
# shellcheck disable=SC2012  # the owner fields of a path made here
ids=$(ls -ldn -- "$tmp" | awk '{ print $3 ":" $4 }')

# fresh — a pool tank, tank/a and tank/b, no account, no delegation,
# empty logs.
fresh() {
    printf 'tank\ntank/a\ntank/b\n' > "$ZFS_STATE"
    : > "$ZFS_STATE.allow"
    : > "$FAKE_PASSWD"
    rm -rf -- "$FAKE_ROOT"
    mkdir -p -- "$FAKE_ROOT"
    logs_reset
}
# logs_reset — the logs emptied, the state kept.
logs_reset() {
    : > "$ZFS_LOG"
    : > "$PW_LOG"
    : > "$USERADD_LOG"
    : > "$SU_RUN_LOG"
    : > "$SETPRIV_LOG"
}
# account NAME HOME — an account this tool made, owning HOME, made 700.
account() {
    mkdir -p -- "$2"
    chmod 700 "$2"
    printf '%s:*:%s:%s:%s:/bin/sh\n' "$1" "$ids" "$mark" "$2" \
        >> "$FAKE_PASSWD"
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
check_eq "$(cat "$SU_RUN_LOG")" "-m zfs-send -c /bin/sh -s mkdir write" \
    "FreeBSD: .ssh and authorized_keys made as the account, through su"
check_eq "$(cat "$SETPRIV_LOG")" "" "FreeBSD: setpriv is not called"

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
check_eq "$(cat "$SU_RUN_LOG")" "-m zfs-send -c /bin/sh -s read" \
    "second run: authorized_keys only read, as the account"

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
uid_gid=$(awk -F: '{ print $3 " --regid " $4 }' "$FAKE_PASSWD")
check_eq "$(cat "$SETPRIV_LOG")" \
    "--reuid $uid_gid --init-groups -- /bin/sh -s mkdir write" \
    "Linux: .ssh and authorized_keys made as the account, through setpriv"
check_eq "$(cat "$SU_RUN_LOG")" "" "Linux: su is not called"
lkeys=$FAKE_ROOT/var/lib/zfs-send/.ssh/authorized_keys
cp -- "$lkeys" "$tmp/keys.before"
logs_reset
run zfs-send-account -f 192.168.200.5 -k "$key" tank/a
check_eq "$out" "zfs-send-account: nothing to change" \
    "Linux: a second run has nothing to change"
# setpriv failing: the run fails, and the file is as it was.
logs_reset
export SETPRIV_FAIL=1
run zfs-send-account -f 10.0.0.5 -k "$key" tank/a
unset SETPRIV_FAIL
check_rc 1 "setpriv failing: the run fails"
check_eq "$(cat "$lkeys")" "$(cat "$tmp/keys.before")" \
    "setpriv failing: authorized_keys unchanged"
check_eq "$(cat "$ZFS_LOG")" "" "setpriv failing: nothing delegated"
export FAKE_UNAME=FreeBSD

# --- an existing account of this tool's: not modified, other lines kept
fresh
account zfs-send "$FAKE_ROOT/home/zs"
mkdir -p -- "$FAKE_ROOT/home/zs/.ssh"
chmod 700 "$FAKE_ROOT/home/zs/.ssh"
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
check_eq "$(cat "$SU_RUN_LOG")" "-m zfs-send -c /bin/sh -s read
-m zfs-send -c /bin/sh -s write" \
    "existing account: the file is read, then written, as the account"

# Modes alone wrong: each fixed as the account, the content kept.
chmod 755 "$FAKE_ROOT/home/zs/.ssh"
chmod 644 "$xkeys"
cp -- "$xkeys" "$tmp/keys.before"
logs_reset
run zfs-send-account -f 192.168.200.5 -k "$key" tank/a
check_rc 0 "modes: succeeds"
check_eq "$(cat "$SU_RUN_LOG")" "-m zfs-send -c /bin/sh -s read
-m zfs-send -c /bin/sh -s chmod-ssh chmod-keys" \
    "modes: both changed as the account"
check_eq "$(mode "$FAKE_ROOT/home/zs/.ssh") $(mode "$xkeys")" \
    "drwx------ -rw-------" "modes: .ssh 700, authorized_keys 600"
check_eq "$(cat "$xkeys")" "$(cat "$tmp/keys.before")" \
    "modes: authorized_keys unchanged"

# su failing: the run fails, and the file is as it was.
printf '%s\n' "ssh-ed25519 AAAAother first@one" > "$xkeys"
cp -- "$xkeys" "$tmp/keys.before"
logs_reset
export SU_FAIL=1
run zfs-send-account -f 192.168.200.5 -k "$key" tank/a
unset SU_FAIL
check_rc 1 "su failing: the run fails"
check_eq "$(cat "$xkeys")" "$(cat "$tmp/keys.before")" \
    "su failing: authorized_keys unchanged"
check_eq "$(cat "$ZFS_LOG")" "" "su failing: nothing delegated"

# An existing account that is not this tool's is refused, and its
# authorized_keys left byte for byte.
# not_ours NAME NEEDLE PASSWD-LINE — the account of PASSWD-LINE, whose
# home is $FAKE_ROOT/root, is refused saying NEEDLE.
not_ours() {
    fresh
    mkdir -p -- "$FAKE_ROOT/root/.ssh"
    printf 'ssh-ed25519 AAAAadmin admin@host\n' \
        > "$FAKE_ROOT/root/.ssh/authorized_keys"
    cp -- "$FAKE_ROOT/root/.ssh/authorized_keys" "$tmp/keys.before"
    printf '%s\n' "$3" > "$FAKE_PASSWD"
    run zfs-send-account -u "${3%%:*}" -f 1.2.3.4 -k "$key" tank/a
    check_rc 1 "$1: refused"
    check_in "$err" "$2" "$1: says why"
    check_eq "$(cat "$PW_LOG")$(cat "$USERADD_LOG")$(cat "$ZFS_LOG")" "" \
        "$1: no pw, no useradd, no zfs allow"
    check_eq "$(cat "$SU_RUN_LOG")" "" "$1: nothing run as the account"
    check_eq "$(cat "$FAKE_ROOT/root/.ssh/authorized_keys")" \
        "$(cat "$tmp/keys.before")" "$1: its authorized_keys unchanged"
}
not_ours "-u root" "root is uid 0" \
    "root:*:0:0:Charlie &:$FAKE_ROOT/root:/bin/sh"
not_ours "uid 0, marked" "toor is uid 0" \
    "toor:*:0:0:$mark:$FAKE_ROOT/root:/bin/sh"
not_ours "-u daemon" "daemon is not this tool's account" \
    "daemon:*:1:1:Owner of many system processes:$FAKE_ROOT/root:/usr/sbin/nologin"
not_ours "home of another" "zfs-send's home $FAKE_ROOT/root is not its own" \
    "zfs-send:*:4242:4242:$mark:$FAKE_ROOT/root:/bin/sh"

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

# A dataset named with a space is one name: its own grants are read as
# its own, and a dataset whose name is a word of it is another one.
fresh
printf 'tank/my data\n' >> "$ZFS_STATE"
printf 'tank/my data\tld\tuser\tzfs-send\t%s\n' \
    bookmark,hold,release,send,send:raw > "$ZFS_STATE.allow"
run zfs-send-account -f 192.168.200.5 -k "$key" "tank/my data"
check_rc 0 "space in a name: succeeds"
check_eq "$(cat "$ZFS_LOG")" "unallow -u zfs-send send:raw tank/my data" \
    "space in a name: its grant is read as its own, send:raw taken back"
again "space in a name" -f 192.168.200.5 -k "$key" "tank/my data"
fresh
printf 'tank/a x\n' >> "$ZFS_STATE"
printf 'tank/a\tld\tuser\tzfs-send\tbookmark,hold,release,send\n' \
    > "$ZFS_STATE.allow"
run zfs-send-account -f 192.168.200.5 -k "$key" "tank/a x"
check_rc 0 "a word of a name: succeeds"
check_eq "$(cat "$ZFS_LOG")" \
    "allow -u zfs-send send,hold,release,bookmark tank/a x
unallow -u zfs-send send,hold,release,bookmark tank/a" \
    "a word of a name: tank/a is not given, its grant taken back"
again "a word of a name" -f 192.168.200.5 -k "$key" "tank/a x"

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
refused "backslash ending -f" 2 "backslashes" -f "1.2.3.4\\" -k "$key" tank/a
refused "backslash in -f" 2 "backslashes" -f '1.2.3.\4' -k "$key" tank/a
refused "no -k" 2 "usage:" -f 1.2.3.4 tank/a
refused "empty -k" 2 "usage:" -f 1.2.3.4 -k '' tank/a
refused "newline -k" 2 "usage:" -f 1.2.3.4 -k "$nl" tank/a
refused "blank -k" 2 "usage:" -f 1.2.3.4 -k ' ' -k "$key" tank/a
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
account zfs-send "$FAKE_ROOT/home/zs"
ln -s "$tmp/elsewhere" "$FAKE_ROOT/home/zs/.ssh"
run zfs-send-account -f 1.2.3.4 -k "$key" tank/a
check_rc 1 "linked .ssh: refused"
check_in "$err" "symbolic link" "linked .ssh: says why"
check_eq "$(cat "$ZFS_LOG")$(cat "$SU_RUN_LOG")" "" \
    "linked .ssh: nothing delegated, nothing run as the account"
if [ ! -e "$tmp/elsewhere" ]; then
    pass "linked .ssh: nothing written there"
else
    fail "linked .ssh: nothing written there"
fi
fresh
account zfs-send "$FAKE_ROOT/home/zs"
mkdir -m 700 -- "$FAKE_ROOT/home/zs/.ssh"
printf 'ssh-ed25519 AAAAadmin admin@host\n' > "$tmp/target"
cp -- "$tmp/target" "$tmp/target.before"
ln -s "$tmp/target" "$FAKE_ROOT/home/zs/.ssh/authorized_keys"
run zfs-send-account -f 1.2.3.4 -k "$key" tank/a
check_rc 1 "linked authorized_keys: refused"
check_in "$err" "symbolic link" "linked authorized_keys: says why"
check_eq "$(cat "$ZFS_LOG")$(cat "$SU_RUN_LOG")" "" \
    "linked authorized_keys: nothing delegated, nothing run as the account"
check_eq "$(cat "$tmp/target")" "$(cat "$tmp/target.before")" \
    "linked authorized_keys: its target unchanged"

# An authorized_keys that is not a regular file is not written into.
fresh
account zfs-send "$FAKE_ROOT/home/zs"
mkdir -p -- "$FAKE_ROOT/home/zs/.ssh/authorized_keys"
chmod 700 "$FAKE_ROOT/home/zs/.ssh"
run zfs-send-account -f 1.2.3.4 -k "$key" tank/a
check_rc 1 "authorized_keys a directory: refused"
check_in "$err" "not a regular file" "authorized_keys a directory: says why"
check_eq "$(cat "$ZFS_LOG")$(cat "$SU_RUN_LOG")" "" \
    "authorized_keys a directory: nothing delegated, nothing run as the account"
check_eq "$(ls -A -- "$FAKE_ROOT/home/zs/.ssh/authorized_keys")" "" \
    "authorized_keys a directory: nothing written in it"

# --- grants to everyone or to the account's groups: named, left
# (ID_GROUPS: the account is in zfs-send and backup, gids 1001 1002.)
fresh
run zfs-send-account -f 1.2.3.4 -k "$key" tank/a
{
    printf 'tank/b\tld\teveryone\t\tsend\n'
    printf 'tank/b\tl\tgroup\tbackup\thold,snapshot\n'
    printf 'tank/b\tld\tgroup\tstaff\trelease\n'
    printf 'tank/b\td\tgroup\t1001\tbookmark\n'
} >> "$ZFS_STATE.allow"
logs_reset
run zfs-send-account -f 1.2.3.4 -k "$key" tank/a
check_rc 0 "shared grants: succeeds"
check_in "$err" "everyone holds send on tank/b" \
    "shared grants: one to everyone on a dataset not given is named"
check_in "$err" "group backup holds hold on tank/b" \
    "shared grants: one to the account's group is named"
check_in "$err" "group 1001 holds bookmark on tank/b" \
    "shared grants: one to the account's group by its id is named"
check_not_in "$err" "staff" "shared grants: one to another group is not"
check_not_in "$err" "snapshot" \
    "shared grants: a permission this tool does not manage is not"
check_eq "$(cat "$ZFS_LOG")" "" "shared grants: none taken back"
check_eq "$out" "zfs-send-account: nothing to change" \
    "shared grants: there is nothing to change"
err_first=$err
run zfs-send-account -f 1.2.3.4 -k "$key" tank/a
check_eq "$err" "$err_first" \
    "shared grants: a second run names them again"
check_eq "$out" "zfs-send-account: nothing to change" \
    "shared grants: a second run has nothing to change"

# On a dataset given, only a grant beyond the run's own is named.
fresh
printf 'tank/a\tld\teveryone\t\tsend\ntank/a\tld\tgroup\tbackup\thold\n' \
    >> "$ZFS_STATE.allow"
run zfs-send-account -p send:raw -f 1.2.3.4 -k "$key" tank/a
check_rc 0 "shared grants given: succeeds"
check_in "$err" "everyone holds send on tank/a" \
    "shared grants given: a send beyond -p is named"
check_not_in "$err" "group backup" \
    "shared grants given: a grant the run makes too is not"
check_not_in "$(cat "$ZFS_LOG")" "unallow" "shared grants given: none taken back"

# --- permission sets granted to the account: named, never taken back
# On a dataset given, the set is named and the grant still made directly.
fresh
{
    printf 'tank/a\ts\tset\t@backup\thold,send,snapshot\n'
    printf 'tank/a\tld\tuser\tzfs-send\t@backup\n'
} >> "$ZFS_STATE.allow"
run zfs-send-account -f 1.2.3.4 -k "$key" tank/a
check_rc 0 "set given: succeeds"
check_in "$err" \
    "zfs-send holds hold,send through @backup on tank/a; left as it is" \
    "set given: the managed permissions it carries are named"
check_not_in "$err" "also holds" "set given: not named as a permission"
check_eq "$(cat "$ZFS_LOG")" \
    "allow -u zfs-send send,hold,release,bookmark tank/a" \
    "set given: the grant made directly, the set not taken back"
check_eq "$(grep -c @backup "$ZFS_STATE.allow")" 2 \
    "set given: the set and its grant kept"
logs_reset
run zfs-send-account -f 1.2.3.4 -k "$key" tank/a
check_eq "$out" "zfs-send-account: nothing to change" \
    "set given: a second run has nothing to change"
check_in "$err" "holds hold,send through @backup on tank/a" \
    "set given: a second run names it again"

# Nested sets, in a cycle, on an ancestor not given; a set holding none
# of the managed permissions; a set whose name holds a space.
fresh
{
    printf 'tank\ts\tset\t@outer\t@inner,snapshot\n'
    printf 'tank\ts\tset\t@inner\trelease,@outer\n'
    printf 'tank\tld\tuser\tzfs-send\t@outer\n'
    printf 'tank/b\ts\tset\t@snap\tsnapshot,diff\n'
    printf 'tank/b\tl\tuser\tzfs-send\t@snap\n'
    printf 'tank/b\ts\tset\t@my set\tbookmark\n'
    printf 'tank/b\td\tuser\tzfs-send\t@my set\n'
} >> "$ZFS_STATE.allow"
cp -- "$ZFS_STATE.allow" "$tmp/allow.before"
run zfs-send-account -f 1.2.3.4 -k "$key" tank/a
check_rc 0 "nested sets: succeeds"
check_in "$err" "zfs-send holds release through @outer on tank; left" \
    "nested sets: a nested set's permission named where it is granted"
check_in "$err" "zfs-send holds release through @outer on tank/a; left" \
    "nested sets: and where it is inherited"
check_in "$err" "zfs-send holds bookmark through @my set on tank/b; left" \
    "nested sets: a set whose name holds a space is named"
check_not_in "$err" "@snap" \
    "nested sets: a set holding no managed permission is not named"
check_not_in "$err" "also holds" "nested sets: no set named as a permission"
check_eq "$(cat "$ZFS_LOG")" \
    "allow -u zfs-send send,hold,release,bookmark tank/a" \
    "nested sets: none taken back"
check_eq "$(grep -v '^tank/a	ld	user' "$ZFS_STATE.allow")" \
    "$(cat "$tmp/allow.before")" "nested sets: every set and grant kept"

# --- -f: nothing that lets a key in from anywhere
for f in '*' '10.0.0.*' 'host?.example.org' '!*' '10.0.0.5,*'; do
    refused "-f $f" 2 "-f: no wildcard: " -f "$f" -k "$key" tank/a
done
for f in 0.0.0.0/0 ::/0 10.0.0.5,::/00; do
    refused "-f $f" 2 "-f: /0 is every address: " -f "$f" -k "$key" tank/a
done
for f in 10.0.0.0/24 fd00::/64 10.0.0.5,fd00::5 vault.example.org \
    '!10.0.0.9,10.0.0.0/24'; do
    fresh
    run zfs-send-account -f "$f" -k "$key" tank/a
    check_rc 0 "-f $f: accepted"
    check_eq "$(cat "$keys")" \
        "restrict,from=\"$f\" ssh-ed25519 $blob backup@vault" \
        "-f $f: from= written as given"
done

# --- what the account's file or a key file holds reaches root's
# terminal printable only: every other byte shows as '?'.
esc=$(printf '\033')
bel=$(printf '\007')
fresh
account zfs-send "$FAKE_ROOT/home/zs"
mkdir -m 700 -- "$FAKE_ROOT/home/zs/.ssh"
printf 'ssh-ed25519 AAAAother x\033]0;owned\007y\n' \
    > "$FAKE_ROOT/home/zs/.ssh/authorized_keys"
printf 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKey9 a\033[2Jb\n' \
    > "$tmp/esc.pub"
run zfs-send-account -f 1.2.3.4 -k "$tmp/esc.pub" tank/a
check_rc 0 "control bytes: succeeds"
check_in "$out" "remove key ssh-ed25519 x?]0;owned?y" \
    "control bytes: the account's comment shown with '?'"
check_in "$out" "add key ssh-ed25519 a?[2Jb" \
    "control bytes: a key file's comment shown with '?'"
check_not_in "$out$err" "$esc" "control bytes: no ESC printed"
check_not_in "$out$err" "$bel" "control bytes: no BEL printed"
printf 'ssh-\033[2Jfoo %s a\n' "$blob" > "$bad"
refused "control bytes in a type" 1 "unknown key type ssh-?[2Jfoo" \
    -f 1.2.3.4 -k "$bad" tank/a
check_not_in "$err" "$esc" "control bytes in a type: no ESC printed"

# --- a key file with CRLF line ends: the CR is not part of the key
for c in '' ' crlf@vault'; do
    fresh
    printf 'ssh-ed25519 %s%s\r\n' "$blob" "$c" > "$tmp/crlf.pub"
    run zfs-send-account -f 1.2.3.4 -k "$tmp/crlf.pub" tank/a
    check_rc 0 "CRLF key${c:+ with a comment}: accepted"
    check_eq "$(cat "$keys")" \
        "restrict,from=\"1.2.3.4\" ssh-ed25519 $blob$c" \
        "CRLF key${c:+ with a comment}: written without the CR"
done

# --- a path at the home of an account not made yet, whatever it is, is
# refused before the account is created, so a refusal changes nothing.
# early NAME NEEDLE OS — under the home of OS, set up by the caller, the
# run, and its -n, refuse saying NEEDLE, and no account is made.
early() {
    export FAKE_UNAME="$3"
    for n in -n ''; do
        logs_reset
        # shellcheck disable=SC2086  # -n, or no argument at all
        run zfs-send-account $n -f 1.2.3.4 -k "$key" tank/a
        check_rc 1 "$1${n:+ $n}: refused"
        check_in "$err" "$2" "$1${n:+ $n}: says why"
        check_eq "$(cat "$PW_LOG")$(cat "$USERADD_LOG")$(cat "$FAKE_PASSWD")" \
            "" "$1${n:+ $n}: no account made"
        check_not_in "$out" "create account" \
            "$1${n:+ $n}: no creation said"
    done
    export FAKE_UNAME=FreeBSD
}
made_here="the home of zfs-send is made by this tool"
fresh
mkdir -p -- "$home"
early "home an empty directory, before the account" \
    "/var/db/zfs-send is there already; $made_here" FreeBSD
fresh
mkdir -p -- "$FAKE_ROOT/var/lib/zfs-send/.ssh"
printf 'ssh-ed25519 AAAAadmin admin@host\n' \
    > "$FAKE_ROOT/var/lib/zfs-send/.ssh/authorized_keys"
early "home a directory with keys, before the account" \
    "/var/lib/zfs-send is there already; $made_here" Linux
check_eq "$(cat "$FAKE_ROOT/var/lib/zfs-send/.ssh/authorized_keys")" \
    "ssh-ed25519 AAAAadmin admin@host" \
    "home a directory with keys, before the account: its keys unchanged"
fresh
mkdir -p -- "$FAKE_ROOT/var/db"
: > "$home"
early "home a file, before the account" \
    "/var/db/zfs-send is there already; $made_here" FreeBSD
fresh
mkdir -p -- "$FAKE_ROOT/var/lib"
ln -s "$tmp" "$FAKE_ROOT/var/lib/zfs-send"
early "home a link, before the account" \
    "/var/lib/zfs-send is there already; $made_here" Linux

check_eq "$(cat "$CHOWN_LOG")" "" "no run called chown"

finish
