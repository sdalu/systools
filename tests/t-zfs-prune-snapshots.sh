#!/bin/sh
# zfs-prune-snapshots: keeps the newest N snapshots of each dataset,
# carries on past a failing one, and refuses what it cannot parse.
# shellcheck source=tests/lib.sh
. "$(dirname -- "$0")/lib.sh"

export ZFS_STATE="$tmp/pool" ZFS_LOG="$tmp/zfs.log"
pool() {
    printf '%s\n' "$@" > "$ZFS_STATE"
    : > "$ZFS_LOG"
}
state() {
    tr '\n' ' ' < "$ZFS_STATE"
}
five='tank/a tank/a@s1 tank/a@s2 tank/a@s3 tank/a@s4 tank/a@s5'

# shellcheck disable=SC2086  # $five is a word list on purpose
pool $five
run zfs-prune-snapshots tank/a
check_rc 0 "keep 1: succeeds"
check_eq "$(state)" "tank/a tank/a@s5 " "keep 1: only the newest survives"
check_eq "$(cat "$ZFS_LOG")" "destroy -- tank/a@%s4" \
    "keep 1: one range destroy, oldest through the second newest"

# shellcheck disable=SC2086
pool $five
run zfs-prune-snapshots -k 2 tank/a
check_eq "$(state)" "tank/a tank/a@s4 tank/a@s5 " "keep 2: the two newest survive"

# shellcheck disable=SC2086
pool $five
run zfs-prune-snapshots -k 0 tank/a
check_eq "$(state)" "tank/a " "keep 0: every snapshot goes"

# shellcheck disable=SC2086
pool $five
run zfs-prune-snapshots -k 5 tank/a
check_rc 0 "keep 5 of 5: succeeds"
check_eq "$(cat "$ZFS_LOG")" "" "keep 5 of 5: nothing destroyed"

pool tank/a 'tank/a/b c' tank/a@s1 'tank/a/b c@x1' tank/a@s2 \
    'tank/a/b c@x2' tank/a@s3
run zfs-prune-snapshots -r tank/a
check_rc 0 "recursive: succeeds"
check_eq "$(state)" "tank/a tank/a/b c tank/a/b c@x2 tank/a@s3 " \
    "recursive: each dataset keeps its own newest, spaces in names too"

# shellcheck disable=SC2086
pool $five
run zfs-prune-snapshots -d tank/a
check_in "$(cat "$ZFS_LOG")" "destroy -d -- tank/a@%s4" "-d asks for deferred destruction"

# shellcheck disable=SC2086
pool $five
run zfs-prune-snapshots -n -v tank/a
check_rc 0 "dry run: succeeds"
check_eq "$(state)" "$five " "dry run: nothing destroyed"
check_eq "$out" "would destroy tank/a@s1
would destroy tank/a@s2
would destroy tank/a@s3
would destroy tank/a@s4" "dry run: zfs shows each snapshot of the range (-n -v passed)"
check_in "$err" "would destroy 4, up to s4" "dry run: -v says would, not did"

pool tank/a tank/b tank/a@s1 tank/a@s2 tank/b@t1 tank/b@t2
export ZFS_FAIL='destroy*tank/a@*'
run zfs-prune-snapshots tank/a tank/b
unset ZFS_FAIL
check_rc 1 "a failing dataset: exit 1"
check_in "$err" "failed to destroy snapshots (tank/a)" "a failing dataset: named"
check_eq "$(state)" "tank/a tank/b tank/a@s1 tank/a@s2 tank/b@t2 " \
    "a failing dataset: the next one is still pruned"

pool tank/b tank/b@t1 tank/b@t2
run zfs-prune-snapshots tank/nosuch tank/b
check_rc 1 "a missing dataset: exit 1"
check_in "$err" "failed to retrieve snapshots (tank/nosuch)" "a missing dataset: named"
check_eq "$(state)" "tank/b tank/b@t2 " "a missing dataset: the next one is still pruned"

for args in '-k x tank/a' '-k -1 tank/a' '-k 1x tank/a' '' '--keep=2 tank/a' \
    '-z tank/a'; do
    # shellcheck disable=SC2086
    pool $five
    # shellcheck disable=SC2086  # each case is a word list
    run zfs-prune-snapshots $args
    check_rc 2 "refuses [$args] as a usage error"
    check_eq "$(state)" "$five " "refuses [$args]: nothing destroyed"
done

# A snapshot lists as itself, so taken for a dataset it would become
# the cut and destroy every older snapshot; a mountpoint is no dataset's
# name either.  Both are refused before anything is destroyed, even when
# a good dataset comes first.
for bad in tank/a@s3 /tank/a; do
    for k in 0 1; do
        # shellcheck disable=SC2086
        pool $five
        run zfs-prune-snapshots -k "$k" tank/a "$bad"
        check_rc 2 "dataset operand $bad, -k $k: a usage error"
        check_in "$err" "give the dataset's name" \
            "dataset operand $bad, -k $k: says what to give"
        check_eq "$(cat "$ZFS_LOG")" "" \
            "dataset operand $bad, -k $k: nothing destroyed"
    done
done

# Two snapshots taken in the same second: creation time cannot order
# them, and zfs lists a tie in the order taken, older first, under
# -S creation.  The newest is the last taken, s3, which must stay.
pool tank/a tank/a@s1 tank/a@s2 tank/a@s3
printf "tank/a@s1 100\ntank/a@s2 200\ntank/a@s3 200\n" > "$tmp/creation"
export ZFS_CREATION="$tmp/creation"
run zfs-prune-snapshots tank/a
unset ZFS_CREATION
check_eq "$(state)" "tank/a tank/a@s3 " \
    "same second: the last taken is kept, the others go"

# A plan that cannot be worked out (awk failing) is a failure, not a
# dataset with nothing to prune.
mkdir -p "$tmp/awkshim"
cat > "$tmp/awkshim/awk" <<SHIM
#!/bin/sh
case "\$*" in *keep=*) echo "awk: failing" >&2; exit 1 ;; esac
exec $(command -v awk) "\$@"
SHIM
chmod +x "$tmp/awkshim/awk"
# shellcheck disable=SC2086
pool $five
PATH=$tmp/awkshim:$PATH
run zfs-prune-snapshots tank/a
PATH=${PATH#"$tmp/awkshim:"}
check_rc 1 "the plan failing: exit 1"
check_in "$err" "failed to plan the prune (tank/a)" "the plan failing: named"
check_eq "$(state)" "$five " "the plan failing: nothing destroyed"

# -v reports what each dataset lost; without it, a run is silent.
# shellcheck disable=SC2086
pool $five
run zfs-prune-snapshots -v tank/a
check_in "$err" "tank/a: destroyed 4, up to s4" "-v: the count and the cut"
# shellcheck disable=SC2086
pool $five
run zfs-prune-snapshots tank/a
check_eq "$err" "" "no -v: silent"
check_eq "$out" "" "no -v: nothing on stdout"

# Without -r a descendant's snapshots are not the dataset's to prune.
pool tank/a tank/a/b tank/a@s1 tank/a/b@x1 tank/a@s2 tank/a/b@x2
run zfs-prune-snapshots tank/a
check_eq "$(state)" "tank/a tank/a/b tank/a/b@x1 tank/a@s2 tank/a/b@x2 " \
    "no -r: the descendants' snapshots stay"

# A dataset with no snapshot: nothing to destroy, even keeping none.
pool tank/a
run zfs-prune-snapshots -k 0 tank/a
check_rc 0 "no snapshots, keep 0: succeeds"
check_eq "$(cat "$ZFS_LOG")" "" "no snapshots, keep 0: no destroy run"

# An empty -k is no number, not every snapshot.
# shellcheck disable=SC2086
pool $five
run zfs-prune-snapshots -k '' tank/a
check_rc 2 "-k '': a usage error"
check_eq "$(state)" "$five " "-k '': nothing destroyed"

# zfs is reached through the tests' stand-in first: the tool adds the
# sbin directories after the PATH it is given, never before.
# shellcheck disable=SC2086
pool $five
export ZFS_PATH_SEEN="$tmp/path-seen"
run zfs-prune-snapshots tank/a
unset ZFS_PATH_SEEN
check_eq "$(cut -d: -f1 < "$tmp/path-seen")" "$fakes" \
    "PATH: the stand-in still first when zfs runs"

finish
