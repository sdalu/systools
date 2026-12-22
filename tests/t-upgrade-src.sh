#!/bin/sh
# upgrade-src: the usage, every refusal of the option checks, the -l
# guard, the hand-off to su with its arguments intact, and -r: the
# command passed to the host, re-attaching, and its refusals; and
# same_state, the comparison of a build's stamp, unmounted_trees, the
# fstab entries offered for mounting, and kernel_ident, a kernel's
# version line, each on its own.
#
# Every run is as a user other than root (ID_U), so the script never
# goes past su, which is a stand-in: nothing is built, installed,
# mounted or checkpointed, whoever runs the suite.
# shellcheck source=tests/lib.sh
. "$(dirname -- "$0")/lib.sh"

export SYSCTL_NCPU=4 ID_U=1001
export SU_ARGV="$tmp/su.argv" SU_CMD="$tmp/su.cmd"
export SSH_ARGV="$tmp/ssh.argv" SSH_LOG="$tmp/ssh.log"
export SCP_ARGV="$tmp/scp.argv"
script=$top/bin/upgrade-src

reset() {
    : > "$SU_ARGV"
    : > "$SU_CMD"
    : > "$SSH_ARGV"
    : > "$SSH_LOG"
    : > "$SCP_ARGV"
}
# touched: what su, ssh and scp were asked, all of it
touched() {
    cat -- "$SU_ARGV" "$SSH_LOG" "$SCP_ARGV"
}

# -h: the usage on stdout, up to the examples
reset
run upgrade-src -h
check_rc 0 "-h: exit 0"
check_in "$out" "usage: upgrade-src [-j njobs]" "-h: the usage on stdout"
check_in "$out" "upgrade-src -K [-F]" "-h: the -K form"
check_in "$out" "upgrade-src -C -M" "-h: the examples"
check_not_in "$out" "Options in detail" "-h: stops before the details"
check_eq "$err" "" "-h: nothing on stderr"

# A usage error: the usage on stderr, exit 2, nothing asked of anyone.
# One argument list a line, split on blanks.
refuse() {
    reset
    # shellcheck disable=SC2086  # split on purpose
    run upgrade-src $1 < /dev/null
    if [ "$rc" = 2 ] && [ -z "$(touched)" ]; then
        case $err in
        *"usage: upgrade-src"*) pass "refused: $1" ; return ;;
        esac
    fi
    fail "refused: $1" "wanted exit 2, the usage on stderr, nothing run"
}
while IFS= read -r args; do
    refuse "$args"
done << 'EOF'
-Z
-p extra
-b -N
-b -E
-b -e EFI/custom/loader.efi
-N -p
-E -R
-N -M
-R -M
-B be1 -b
-B be1 -E
-B be1 -e EFI/custom/loader.efi
-K -b
-K -N
-K -p
-K -R
-K -B be1
-K -s src.conf
-K -m make.conf
-K -j 2
-N -E
-E -N
-F
-F -p
-C -b
-C -E
-C -K
-B -x
-B a/b
-B a:b
-e /EFI/BOOT/bootx64.efi
-e .
-e ..
-e ../loader.efi
-e EFI/../../loader.efi
-e EFI/freebsd/
-B .
-B ..
-j 0
-j 00
-j x
-j 08
-j 010
-j 00012
-j 99999
-N -j 2
-E -j 2
EOF

# the empty values, which a line cannot carry
for opt in -B -e -j -l -m -r -s; do
    reset
    run upgrade-src "$opt" '' < /dev/null
    if [ "$rc" = 2 ] && [ -z "$(touched)" ]; then
        pass "refused: $opt ''"
    else
        fail "refused: $opt ''" "wanted exit 2, nothing run"
    fi
done
reset
run upgrade-src -B 'a b' < /dev/null
check_rc 2 "refused: -B with a space (efibootmgr's listing splits on it)"

# -l inside /usr/src: the build would see the log grow
reset
run upgrade-src -l /usr/src/upgrade.log < /dev/null
check_rc 1 "-l in /usr/src: exit 1"
check_in "$err" "cannot be inside /usr/src" "-l in /usr/src: said so"
check_eq "$(touched)" "" "-l in /usr/src: refused before su"

# Not root: restart through su, the arguments sh-quoted in the
# environment, so a quote or a ! (a csh history event) arrives intact.
reset
run upgrade-src -C -M -s "it's!.conf" < /dev/null
check_rc 0 "not root: su's status"
check_in "$err" "restarting through su" "not root: said so"
check_eq "$(tr '\n' ' ' < "$SU_ARGV")" \
    "root -c exec /bin/sh -c \"\$UPGRADE_SRC_SU\" " \
    "not root: su runs a fixed line, the arguments in the environment"
cmd=$(cat -- "$SU_CMD")
check_in "$cmd" "exec /bin/sh " "not root: the command runs sh"
# in a subshell: a quoting broken there is a syntax error, which would
# end this file
words=$( (eval "set -- ${cmd#exec /bin/sh }" && printf '%s|' "$@") 2>&1)
check_eq "$words" "$script|-C|-M|-s|it's!.conf|" \
    "not root: the script and its arguments, unquoted, as given"

reset
run upgrade-src -s "$(printf 'a\nb')" < /dev/null
check_rc 1 "not root, a newline: exit 1"
check_in "$err" "newline" "not root, a newline: said so"
check_eq "$(touched)" "" "not root, a newline: su not run"

# what the refusals must not take: forms that reach su
for args in "-K -F" "-B auto -F -C -M" "-N -s s.conf -m m.conf" \
    "-E -e EFI/custom/loader.efi" "-b -p -j 8" "-j 12" "-j 9999"; do
    reset
    # shellcheck disable=SC2086  # split on purpose
    run upgrade-src $args < /dev/null
    if [ "$rc" = 0 ] && [ -s "$SU_ARGV" ]; then
        pass "accepted: $args"
    else
        fail "accepted: $args" "wanted su to be reached"
    fi
done

# -r, a run already going on the host: re-attach, copy nothing
reset
run upgrade-src -r host -p < /dev/null
check_rc 0 "-r, session exists: ssh's status"
check_in "$err" "re-attaching" "-r, session exists: said so"
check_eq "$(cat -- "$SCP_ARGV")" "" "-r, session exists: the script not copied"
check_eq "$(tail -n 1 "$SSH_LOG")" \
    "-t root@host tmux attach-session -t upgrade-src" \
    "-r, session exists: attaches as root"

# -r, no session: copy, then run in a new tmux session with the options
export SSH_EXIT_IF='*has-session*' SSH_EXIT=1
reset
run upgrade-src -r admin@host -C -M -j 3 -s /etc/src-pi.conf < /dev/null
check_rc 0 "-r: ssh's status"
check_eq "$(head -n 1 "$SSH_LOG")" \
    "admin@host tmux has-session -t upgrade-src" "-r: asks for a session first"
check_eq "$(tr '\n' ' ' < "$SCP_ARGV")" \
    "-q $script admin@host:/var/tmp/upgrade-src.admin.sh.new " \
    "-r user@host: the copy is the user's own"
last=$(tail -n 1 "$SSH_LOG")
check_in "$last" "-t admin@host sh -c" "-r: runs through sh, root's shell may be csh"
check_in "$last" "tmux new-session -s upgrade-src" "-r: in tmux"
check_in "$last" "\; set-option set-titles on \; set-option set-titles-string '\\''#T'\\''" \
    "-r: the tmux session passes the step's title out"
check_in "$last" "-M -C -s" "-r: -M and -C passed on"
check_in "$last" "/etc/src-pi.conf" "-r: -s passed on"
check_not_in "$last" " -r " "-r: not passed on"
check_eq "$(cat -- "$SU_ARGV")" "" "-r: no su on this side"

reset
run upgrade-src -r host -b < /dev/null
check_in "$(cat -- "$SCP_ARGV")" "root@host:/var/tmp/upgrade-src.sh.new" \
    "-r host: as root, the root copy"
unset SSH_EXIT_IF SSH_EXIT

# -r refusals: before anything is copied
export SSH_EXIT_IF='*has-session*' SSH_EXIT=255
reset
run upgrade-src -r host < /dev/null
check_rc 1 "-r, ssh fails: exit 1"
check_in "$err" "cannot ssh to root@host" "-r, ssh fails: said so"
check_eq "$(cat -- "$SCP_ARGV")" "" "-r, ssh fails: nothing copied"
unset SSH_EXIT_IF SSH_EXIT

export SSH_EXIT_IF='*has-session*' SSH_EXIT=1 SCP_EXIT=1
reset
run upgrade-src -r host < /dev/null
check_rc 1 "-r, scp fails: exit 1"
check_in "$err" "cannot copy to root@host" "-r, scp fails: said so"
check_eq "$(wc -l < "$SSH_LOG" | tr -d ' ')" 1 "-r, scp fails: nothing run"
unset SSH_EXIT_IF SSH_EXIT SCP_EXIT

reset
run upgrade-src -r 'a b@host' < /dev/null
check_rc 1 "-r, a bad user: exit 1"
check_in "$err" "bad user name" "-r, a bad user: said so"
check_eq "$(touched)" "" "-r, a bad user: nothing run"

reset
run upgrade-src -r host -s 'a!b' < /dev/null
check_rc 1 "-r, a ! in a value: exit 1"
check_in "$err" "through csh" "-r, a ! in a value: said so"
check_eq "$(touched)" "" "-r, a ! in a value: nothing run"

# same_state, the -N check of the build's stamp, taken out of the
# script: no run gets that far as a user.  A src.conf or make.conf is
# compared by its contents (the hash, last field), not its path.
sed -n '/^same_state() {/,/^}/p' "$script" > "$tmp/same_state.sh"
cat > "$tmp/same_state.drv" << 'EOF'
die() { echo "ERROR: $*" >&2; exit 1; }
. "$1/same_state.sh"
same_state "$(cat "$1/build")" "$(cat "$1/now")" '^$'
EOF
# compare BUILD NOW — the two states, one | between lines; sets rc,
# out and err as run does
compare() {
    printf '%s\n' "$1" | tr '|' '\n' > "$tmp/build"
    printf '%s\n' "$2" | tr '|' '\n' > "$tmp/now"
    rc=0
    # shellcheck disable=SC2086  # SH may carry options: SH='bash --posix'
    $SH "$tmp/same_state.drv" "$tmp" > "$tmp/out" 2> "$tmp/err" || rc=$?
    out=$(cat "$tmp/out")
    err=$(cat "$tmp/err")
}
base='commit c1|changes h1'
compare "$base|SRCCONF /etc/src.bhyve.conf aaa|__MAKE_CONF /etc/make.bhyve.conf bbb|KERNCONF BHYVE" \
    "$base|SRCCONF /etc/src.conf aaa|__MAKE_CONF /etc/make.conf bbb|KERNCONF BHYVE"
check_rc 0 "stamp: same contents under other paths, accepted"
check_eq "$err" "" "stamp: same contents, nothing said"

compare "$base|SRCCONF /etc/src.bhyve.conf absent|KERNCONF GENERIC" \
    "$base|SRCCONF /etc/src.conf absent|KERNCONF GENERIC"
check_rc 0 "stamp: absent at both, accepted"

compare "$base|SRCCONF /etc/my src.conf aaa|__MAKE_CONF /etc/make.conf bbb|KERNCONF BHYVE" \
    "$base|SRCCONF /etc/src.conf ccc|__MAKE_CONF /etc/make.conf bbb|KERNCONF BHYVE"
check_rc 1 "stamp: other contents, refused"
check_in "$err" "SRCCONF: the build read /etc/my src.conf" \
    "stamp: other contents, the build's path said, spaces kept"
check_in "$err" "-SRCCONF /etc/my src.conf aaa" "stamp: the build's line in the diff"
check_not_in "$err" "__MAKE_CONF: the build read" \
    "stamp: the matching make.conf not reported"
check_not_in "$err" "+__MAKE_CONF" "stamp: the matching make.conf not a diff line"

compare "$base|SRCCONF /etc/src.conf aaa|KERNCONF BHYVE" \
    "$base|SRCCONF /etc/src.conf aaa|KERNCONF GENERIC"
check_rc 1 "stamp: another KERNCONF, refused"

compare "$base|SRCCONF /etc/src.conf aaa|KERNCONF BHYVE" \
    "commit c2|changes h1|SRCCONF /etc/src.conf aaa|KERNCONF BHYVE"
check_rc 1 "stamp: another commit, refused"

# unmounted_trees, the fstab entries of the trees offered for mounting,
# taken out of the script; mount -p is a function reading a file
sed -n '/^unmounted_trees() {/,/^}/p' "$script" \
    | sed "s|/etc/fstab|$tmp/fstab|" > "$tmp/unmounted_trees.sh"
cat > "$tmp/unmounted_trees.drv" << 'EOF'
SRCDIR=/usr/src
dir=$1
mount() { cat "$dir/mount-p"; }
. "$dir/unmounted_trees.sh"
unmounted_trees "$2"
EOF
cat > "$tmp/fstab" << 'EOF'
# nas:/export/old /usr/src nfs ro 0 0
/dev/ada0p2 / ufs rw 1 1
nas:/export/src /usr/src nfs ro,noauto 0 0
nas:/export/o2 /usr/obj/usr/src nfs ro 0 0
nas:/export/obj /usr/obj nfs ro,noauto 0 0
nas:/export/objx /usr/objx nfs ro 0 0
nas:/export/data /mnt/data nfs ro 0 0
EOF
# trees MOUNTED OBJ — the entries offered when MOUNTED is mount -p's
# output; sets rc, out and err as run does
trees() {
    printf '%s\n' "$1" > "$tmp/mount-p"
    rc=0
    # shellcheck disable=SC2086  # SH may carry options: SH='bash --posix'
    $SH "$tmp/unmounted_trees.drv" "$tmp" "$2" > "$tmp/out" 2> "$tmp/err" \
        || rc=$?
    out=$(cat "$tmp/out")
    err=$(cat "$tmp/err")
}
nl='
'
trees "/dev/ada0p2 / ufs rw 1 1" /usr/obj
check_eq "$out" "/usr/obj nas:/export/obj nfs$nl/usr/obj/usr/src nas:/export/o2 nfs$nl/usr/src nas:/export/src nfs" \
    "mount offer: src, obj and below it, parents first; not objx, not others"
trees "/dev/ada0p2 / ufs rw 1 1${nl}nas:/export/o2 /usr/obj/usr/src nfs ro 0 0" \
    /usr/obj
check_not_in "$out" "/usr/obj/usr/src" "mount offer: a mounted one left out"
trees "/dev/ada0p2 / ufs rw 1 1" ''
check_eq "$out" "/usr/src nas:/export/src nfs" "mount offer, -K: the source tree only"

# kernel_ident, the version line compared between the built, installed
# and running kernels, taken out of the script and run on a stand-in
# kernel file: binary around the SCCS string, NUL-terminated
sed -n '/^kernel_ident() {/,/^}/p' "$script" > "$tmp/kernel_ident.sh"
printf '\177ELF\000\001junk\000@(#)FreeBSD 15.2-RELEASE releng/15.2-n1-abcdef012345 BHYVE\000more\000@(#)FreeBSD other\000' \
    > "$tmp/kernel"
# shellcheck disable=SC2086,SC2016  # SH may carry options; $1 is that sh's
out=$($SH -c '. "$1/kernel_ident.sh"; kernel_ident "$1/kernel"' sh "$tmp")
check_eq "$out" "FreeBSD 15.2-RELEASE releng/15.2-n1-abcdef012345 BHYVE" \
    "kernel version line: the first SCCS string, without @(#), to the NUL"
# shellcheck disable=SC2086,SC2016  # SH may carry options; $1 is that sh's
out=$($SH -c '. "$1/kernel_ident.sh"; kernel_ident "$1/none"' sh "$tmp")
check_eq "$out" "" "kernel version line: none for a missing file"

# -h after another option: the help too, as asked for
reset
run upgrade-src -p -h
check_rc 0 "-h after an option: exit 0"
check_in "$out" "usage: upgrade-src [-j njobs]" \
    "-h after an option: the usage on stdout"
check_eq "$(touched)" "" "-h after an option: nothing asked of anyone"

# install_cmd, the -N command printed for the user to run, taken out of
# the script with shword and shquote: no run gets that far as a user.
# Read back by a shell, its words are the paths as given.
sed -n '/^shquote() {/p; /^shword() {/,/^}/p; /^install_cmd() {/,/^}/p' \
    "$script" > "$tmp/words.sh"
cat > "$tmp/words.drv" << 'EOF'
. "$1/words.sh"
SELF=$2 OPT_SRCCONF=$3 SRCCONF=$3 OPT_MAKECONF=$4 __MAKE_CONF=$4
install_cmd
EOF
# printed SELF SRCCONF MAKECONF — install_cmd's line; sets out
printed() {
    out=$($SH "$tmp/words.drv" "$tmp" "$1" "$2" "$3")
}
printed /root/upgrade-src "" ""
check_eq "$out" "/root/upgrade-src -N" "install_cmd: no -s, no -m"
printed /root/upgrade-src /etc/src-pi.conf /etc/make-pi.conf
check_eq "$out" "/root/upgrade-src -N -s /etc/src-pi.conf -m /etc/make-pi.conf" \
    "install_cmd: plain paths as they are"
printed "/root/my tools/upgrade-src" "/etc/src pi.conf" "/etc/it's.conf"
eval "set -- $out"
check_eq "$#|${1-}|${4-}|${6-}" "6|/root/my tools/upgrade-src|/etc/src pi.conf|/etc/it's.conf" \
    "install_cmd: a space, a quote: read back as given"

# next_steps, what the end of an install says is left, taken out of the
# script: delete-old-libs only once the world is in, else the -N run
sed -n '/^shquote() {/p; /^shword() {/,/^}/p; /^install_cmd() {/,/^}/p;
    /^next_steps() {/,/^}/p' "$script" > "$tmp/next_steps.sh"
cat > "$tmp/next_steps.drv" << 'EOF'
. "$1/next_steps.sh"
SELF=/root/upgrade-src OPT_SRCCONF= OPT_MAKECONF= SRCDIR=/usr/src MAKE_ENV=
KERNEL_INSTALLED=$2 WORLD_INSTALLED=$3
next_steps
EOF
# shellcheck disable=SC2086  # SH may carry options: SH='bash --posix'
out=$($SH "$tmp/next_steps.drv" "$tmp" yes no)
check_not_in "$out" "delete-old-libs" \
    "next steps, kernel only: no delete-old-libs, the old world needs them"
check_in "$out" "/root/upgrade-src -N" "next steps, kernel only: the -N run"
# shellcheck disable=SC2086  # SH may carry options: SH='bash --posix'
out=$($SH "$tmp/next_steps.drv" "$tmp" yes yes)
check_in "$out" "make delete-old-libs" "next steps, world installed: delete-old-libs"
check_not_in "$out" "upgrade-src -N" "next steps, world installed: no -N run"

# world_kernel_ok, the question before a world goes on a kernel not
# booted, taken out of the script with new_major; the answer is no
sed -n '/^new_major() {/,/^}/p; /^world_kernel_ok() {/,/^}/p' "$script" \
    > "$tmp/world_kernel_ok.sh"
cat > "$tmp/world_kernel_ok.drv" << 'EOF'
ask() { echo "ASK: $1"; return 1; }
uname() { echo 14.3-RELEASE-p2; }
. "$1/world_kernel_ok.sh"
NEW_KERNEL="FreeBSD $2-RELEASE releng/$2-n1-abcdef012345 GENERIC"
KERNEL_INSTALLED=$3 KERNEL_STATE=$4
world_kernel_ok
EOF
# world_ok RELEASE INSTALLED STATE — world_kernel_ok's answer; sets rc,
# out and err as run does
world_ok() {
    rc=0
    # shellcheck disable=SC2086  # SH may carry options: SH='bash --posix'
    $SH "$tmp/world_kernel_ok.drv" "$tmp" "$1" "$2" "$3" \
        > "$tmp/out" 2> "$tmp/err" || rc=$?
    out=$(cat "$tmp/out")
    err=$(cat "$tmp/err")
}
world_ok 15.1 yes ''
check_rc 1 "new major, kernel installed by this run: world refused on no"
check_in "$err" "installed but not booted" \
    "new major, kernel installed by this run: said so"
world_ok 15.1 no installed
check_rc 1 "new major, kernel installed before: world refused on no"
world_ok 14.4 yes ''
check_rc 0 "same major, kernel installed by this run: no question"
check_eq "$out" "" "same major, kernel installed by this run: nothing asked"

# built_commit, the commit a build without a stamp was made from, read
# from vers.c, taken out of the script
sed -n '/^built_commit() {/,/^}/p' "$script" > "$tmp/built_commit.sh"
# commit_of VERSTR — built_commit on a vers.c with that VERSTR; sets out
commit_of() {
    printf '#define VERSTR "%s\\n"\n' "$1" > "$tmp/vers.c"
    # shellcheck disable=SC2086,SC2016  # SH may carry options; $1 is that sh's
    out=$($SH -c '. "$1/built_commit.sh"; built_commit "$1/vers.c"' sh "$tmp")
}
commit_of "FreeBSD 15.1-RELEASE releng/15.1-n283611-88e7371d9dc2 GENERIC"
check_eq "$out" "88e7371d9dc2" \
    "built commit, a reproducible build: the hash before the ident"
commit_of "FreeBSD 15.1-RELEASE #0 releng/15.1-n283611-88e7371d9dc2-dirty: Mon Dec  1 10:00:00 CET 2026"
check_eq "$out" "88e7371d9dc2" "built commit, a dated build: the hash"

# log_in_srcdir, the -l guard, taken out of the script: it judges the
# path the log will have, through .. and symlinks, never its text
sed -n '/^resolve_path() {/,/^}/p; /^log_in_srcdir() {/,/^}/p' "$script" \
    > "$tmp/log_in_srcdir.sh"
cat > "$tmp/log_in_srcdir.drv" << 'EOF'
. "$1/log_in_srcdir.sh"
SRCDIR=$2
cd -- "$3" || exit 3
log_in_srcdir "$4"
EOF
mkdir -p "$tmp/src/sys" "$tmp/tmp" "$tmp/src2"
ln -s src "$tmp/srclink"
ln -s src2 "$tmp/src2link"
# inside SRCDIR CWD LOG — whether the guard holds LOG, from CWD, inside
inside() {
    rc=0
    # shellcheck disable=SC2086  # SH may carry options: SH='bash --posix'
    $SH "$tmp/log_in_srcdir.drv" "$tmp" "$1" "$2" "$3" || rc=$?
}
inside "$tmp/src" "$tmp/src/sys" ../../tmp/run.log
check_rc 1 "-l, .. out of the source tree: accepted"
inside "$tmp/src" "$tmp/src/sys" ../run.log
check_rc 0 "-l, .. still in the source tree: refused"
inside "$tmp/src" "$tmp" srclink/new/run.log
check_rc 0 "-l, through a symlink into it, a directory still to make: refused"
inside "$tmp/src2link" "$tmp" "$tmp/src2link/run.log"
check_rc 0 "-l, the source tree a symlink, named by it: refused"
inside "$tmp/src2link" "$tmp" "$tmp/src2/run.log"
check_rc 0 "-l, the source tree a symlink, named by its target: refused"
ln -s src/up.log "$tmp/dangle.log"
inside "$tmp/src" "$tmp" "$tmp/dangle.log"
check_rc 0 "-l, a dangling symlink leading into it: refused"
ln -s dangle2.log "$tmp/dangle1.log"
ln -s src/sys/up.log "$tmp/dangle2.log"
inside "$tmp/src" "$tmp" dangle1.log
check_rc 0 "-l, a chain of symlinks, the last dangling, into it: refused"
ln -s tmp/up.log "$tmp/dangle3.log"
inside "$tmp/src" "$tmp" dangle3.log
check_rc 1 "-l, a dangling symlink leading out of it: accepted"
ln -s loop.log "$tmp/loop.log"
inside "$tmp/src" "$tmp" loop.log
check_rc 1 "-l, a symlink loop: judged, not followed forever"

# the EFI removable-media loader name, taken out of the script, under
# a uname -m stub
sed -n '/^case .*uname -m/,/^esac/p' "$script" > "$tmp/bootefi.sh"
# bootefi MACHINE — the loader name for that uname -m; sets out
bootefi() {
    # shellcheck disable=SC2086,SC2016  # SH may carry options; $1 is that sh's
    out=$($SH -c 'm=$2; uname() { echo "$m"; }; . "$1/bootefi.sh"
        echo "$BOOTEFI"' \
        sh "$tmp" "$1")
}
bootefi arm
check_eq "$out" "bootarm.efi" "boot loader name, arm: bootarm.efi"
bootefi arm64
check_eq "$out" "bootaa64.efi" "boot loader name, arm64: bootaa64.efi"

finish
