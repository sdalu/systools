#!/bin/sh
# upgrade-src: the usage, every refusal of the option checks, the -l
# guard, the hand-off to su with its arguments intact, and -r: the
# command passed to the host, re-attaching, and its refusals.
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
-j 0
-j x
EOF

# the empty values, which a line cannot carry
for opt in -B -j -r; do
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
    "-E -e EFI/custom/loader.efi" "-b -p -j 8"; do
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

finish
