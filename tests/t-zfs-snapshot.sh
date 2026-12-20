#!/bin/sh
# zfs-snapshot: today's snapshot, the weekly and 6-month expiries, the
# month-end window, the walk from the last run, failure handling, and
# the refusals.
# shellcheck source=tests/lib.sh
. "$(dirname -- "$0")/lib.sh"

export ZFS_STATE="$tmp/pool" ZFS_LOG="$tmp/zfs.log"
pool() {
    printf 'tank/fs\n' > "$ZFS_STATE"
    for d; do
        printf 'tank/fs@%s\n' "$d" >> "$ZFS_STATE"
    done
    : > "$ZFS_LOG"
}
state() {
    sed -n 's/^tank\/fs@//p' "$ZFS_STATE" | sort | tr '\n' ' '
}
# on DATE [ARG...] — run zfs-snapshot on DATE, the day date(1) gives it.
on() {
    export FAKE_TODAY="$1"
    shift
    run zfs-snapshot "$@"
    unset FAKE_TODAY
}

# 2026-10-19 is a Monday: 10-12 (a weekday, a week old) and 04-19 (six
# months old) expire.  10-11 is a Sunday and stays; 04-12 reached six
# months a week ago, so expiring it was that run's job, not this one's.
pool 2026-04-12 2026-04-19 2026-10-11 2026-10-12
on 2026-10-19 tank/fs
check_rc 0 "weekday: succeeds"
check_eq "$(state)" "2026-04-12 2026-10-11 2026-10-19 " \
    "weekday: snapshot taken, last week's weekday and 6-month one gone"

pool 2026-10-11
on 2026-10-18 tank/fs
check_eq "$(state)" "2026-10-11 2026-10-18 " "Sunday: last Sunday's snapshot is kept"

# Six months before 2026-02-28 is 2025-08-28; before 2026-03-01 it is
# 2025-09-01.  Nothing maps to 08-29..08-31, which must still expire.
# 2026-02-27 is the last run, the day before: the walk covers the one day.
pool 2025-08-27 2025-08-28 2025-08-29 2025-08-30 2025-08-31 2025-09-01 \
    2025-09-02 2026-02-27
on 2026-02-28 tank/fs
check_eq "$(state)" "2025-08-27 2025-08-29 2025-08-30 2025-08-31 2025-09-01 2025-09-02 2026-02-27 2026-02-28 " \
    "2026-02-28: only 2025-08-28 expires"
on 2026-03-01 tank/fs
check_eq "$(state)" "2025-08-27 2025-09-02 2026-02-27 2026-02-28 2026-03-01 " \
    "2026-03-01: 08-29 through 09-01 expire, none left behind"

# No run from 2026-10-13 to 10-16, nor on 10-18.  The run of the 17th
# expires the Friday 10-09, a week old on a day without a run; the run
# of the 19th expires 04-18, six months old on the 18th.
pool 2026-04-17 2026-04-18 2026-04-19 2026-10-09 2026-10-10 2026-10-11 \
    2026-10-12
on 2026-10-17 tank/fs
check_eq "$(state)" "2026-04-18 2026-04-19 2026-10-11 2026-10-12 2026-10-17 " \
    "missed run: the dates due on the days without a run expire"
on 2026-10-19 tank/fs
check_rc 0 "missed run: succeeds"
check_eq "$(state)" "2026-10-11 2026-10-17 2026-10-19 " \
    "missed run: the skipped day's expiries are done by the next run"

# The last run is 2026-10-14, so the marks are walked from 04-14 and
# 10-07, both left alone as that run's own business, like everything
# older: 2015-03-10 and the Tuesday 10-06 are kept snapshots.
pool 2015-03-10 2026-04-14 2026-04-16 2026-10-06 2026-10-07 2026-10-08 \
    2026-10-14
on 2026-10-19 tank/fs
check_rc 0 "older than the last run's marks: succeeds"
check_eq "$(state)" "2015-03-10 2026-04-14 2026-10-06 2026-10-07 2026-10-14 2026-10-19 " \
    "older than the last run's marks: kept, the days since expired"

# Nothing dated before today: the marks are walked from yesterday, one
# weekly date and one 6-month date.
pool manual 2026-10-25
on 2026-10-19 -vv tank/fs
check_rc 0 "no earlier dated snapshot: succeeds"
check_in "$err" "no earlier dated snapshot, expiring as from 2026-10-18" \
    "no earlier dated snapshot: yesterday stands for the last run"
check_eq "$(printf '%s\n' "$err" | sed -n 's/.*: no tank\/fs@\(.*\) to destroy$/\1/p' | tr '\n' ' ')" \
    "2026-10-12 2026-04-19 " \
    "no earlier dated snapshot: yesterday's two dates looked for, no other"
check_eq "$(state)" "2026-10-19 2026-10-25 manual " \
    "no earlier dated snapshot: nothing destroyed"

pool 2026-04-17 2026-04-18 2026-10-09 2026-10-17
export ZFS_FAIL='list*-d 1*'
on 2026-10-19 tank/fs
unset ZFS_FAIL
check_rc 1 "listing fails: exit 1"
check_in "$err" "cannot list the snapshots of tank/fs" "listing fails: said so"
check_not_in "$(cat "$ZFS_LOG")" "destroy" "listing fails: nothing destroyed"
check_eq "$(state)" "2026-04-17 2026-04-18 2026-10-09 2026-10-17 2026-10-19 " \
    "listing fails: today's snapshot is all that changed"

# The last run is 2026-09-28: not 09-31, which is no date, nor 10-15x,
# nor 10-25, which is after today.  From 09-31 read as 10-01 the
# Wednesday 09-23 would stay; from 10-25 nothing would go.  09-28 itself,
# six days back, stays, and so does 03-28, the last run's own share.
pool manual 2026-03-28 2026-09-23 2026-09-28 2026-09-31 2026-10-15x \
    2026-10-25
on 2026-10-04 -vv tank/fs
check_rc 0 "other names: succeeds"
check_in "$err" "last run was 2026-09-28" \
    "other names: the last run is the newest real date before today"
check_eq "$(state)" "2026-03-28 2026-09-28 2026-09-31 2026-10-04 2026-10-15x 2026-10-25 manual " \
    "other names: non-dates and later dates untouched, 09-23 expired"

pool 2026-10-12 2026-10-19
on 2026-10-19 -v tank/fs
check_rc 0 "already taken today: not an error"
check_in "$err" "tank/fs@2026-10-19 already exists" "already taken today: said so"
check_not_in "$(cat "$ZFS_LOG")" "snapshot" "already taken today: not retaken"
check_eq "$(state)" "2026-10-19 " "already taken today: expiry still runs"

pool 2026-04-19 2026-10-12
export ZFS_FAIL='snapshot*'
on 2026-10-19 tank/fs
unset ZFS_FAIL
check_rc 1 "snapshot fails: exit 1"
check_eq "$(state)" "2026-04-19 2026-10-12 " \
    "snapshot fails: nothing expires without its replacement"

pool 2026-04-19 2026-10-12
export ZFS_FAIL='destroy*2026-10-12'
on 2026-10-19 tank/fs
unset ZFS_FAIL
check_rc 1 "one destroy fails: exit 1"
check_eq "$(state)" "2026-10-12 2026-10-19 " "one destroy fails: the other still runs"

pool 2026-04-19 2026-10-12
on 2026-10-19 -r tank/fs
check_in "$(cat "$ZFS_LOG")" "snapshot -r -- tank/fs@2026-10-19" "-r: recursive snapshot"
check_in "$(cat "$ZFS_LOG")" "destroy -r -- tank/fs@2026-10-12" "-r: recursive destroy"

pool 2026-04-19 2026-10-12
on 2026-10-19 -n tank/fs
check_rc 0 "dry run: succeeds"
check_eq "$(state)" "2026-04-19 2026-10-12 " "dry run: the pool is untouched"
check_in "$err" "would run: zfs snapshot -- tank/fs@2026-10-19" "dry run: shows the snapshot"
check_in "$err" "would run: zfs destroy -- tank/fs@2026-04-19" "dry run: shows the expiry"

pool
run zfs-snapshot tank/fs
check_eq "$(state)" "$(date +%Y-%m-%d) " "no date set: the real date"

pool
on 0999-01-01 -n tank/fs
check_rc 0 "a year with a leading zero: not read as octal"
check_in "$err" "tank/fs@0999-01-01" "a year with a leading zero: the snapshot named as given"

for args in '-p 2026-02-30 tank/fs' '-p 2026-13-01 tank/fs' \
    '-p 26-1-1 tank/fs' '-p hourly tank/fs' '' 'tank/fs tank/fs' \
    '--recursive tank/fs' '-z tank/fs' '-t 2026-10-19 tank/fs' \
    '-D tank/fs' '-G 6 tank/fs'; do
    pool 2026-10-12
    # shellcheck disable=SC2086  # each case is a word list
    run zfs-snapshot $args
    check_rc 2 "refuses [$args] as a usage error"
    check_eq "$(cat "$ZFS_LOG")" "" "refuses [$args]: touches nothing"
done

pool
on 2026-10-19 tank/nosuch
check_rc 1 "a missing dataset: exit 1"
check_in "$err" "cannot open 'tank/nosuch'" "a missing dataset: zfs's own word kept"
check_in "$err" "cannot query dataset tank/nosuch" "a missing dataset: said so"

# zfs failing on an existing dataset is not read as the dataset missing.
pool 2026-10-12
export ZFS_FAIL='list -H -o name -- tank/fs'
on 2026-10-19 tank/fs
unset ZFS_FAIL
check_rc 1 "zfs failing on the dataset: exit 1"
check_in "$err" "injected failure" "zfs failing on the dataset: zfs's own word kept"
check_not_in "$err" "doesn't exist" "zfs failing on the dataset: not called missing"

# An empty -p is no date, not today.
pool 2026-10-12
run zfs-snapshot -p '' tank/fs
check_rc 2 "-p '': a usage error"
check_eq "$(cat "$ZFS_LOG")" "" "-p '': touches nothing"

# Year 0000 is refused: the arithmetic before it would make names that
# are no dates.
pool 2026-10-12
run zfs-snapshot -p 0000-03-05 tank/fs
check_rc 2 "year 0000: a usage error"
check_in "$err" "no date before 0001-01-01: 0000-03-05" "year 0000: said so"
check_eq "$(cat "$ZFS_LOG")" "" "year 0000: touches nothing"

# -r: a child without today's snapshot (an earlier run without -r took
# the parent's) stops the run before anything is destroyed.
pool 2026-10-12 2026-10-18 2026-10-19
printf 'tank/fs/child\ntank/fs/child@2026-10-12\ntank/fs/child@2026-10-18\n' \
    >> "$ZFS_STATE"
on 2026-10-19 -r tank/fs
check_rc 1 "-r, a child without today's snapshot: exit 1"
check_in "$err" "tank/fs/child has no snapshot 2026-10-19" \
    "-r, a child without today's snapshot: named"
check_not_in "$(cat "$ZFS_LOG")" "destroy" \
    "-r, a child without today's snapshot: nothing destroyed"

# The existence check needs no grep: one failing is not "none there".
mkdir -p "$tmp/grepshim"
cat > "$tmp/grepshim/grep" <<SHIM
#!/bin/sh
[ "\$#" -ne 3 ] || { echo "grep: failing" >&2; exit 2; }
exec $(command -v grep) "\$@"
SHIM
chmod +x "$tmp/grepshim/grep"
pool 2026-10-12 2026-10-18
PATH=$tmp/grepshim:$PATH
on 2026-10-19 tank/fs
PATH=${PATH#"$tmp/grepshim:"}
check_eq "$(state)" "2026-10-18 2026-10-19 " "grep failing: the snapshot due still destroyed"

# A listing that cannot be sorted is a failure, exit 1.
mkdir -p "$tmp/sortshim"
printf '#!/bin/sh\necho "sort: failing" >&2\nexit 2\n' > "$tmp/sortshim/sort"
chmod +x "$tmp/sortshim/sort"
pool 2026-10-12 2026-10-18
PATH=$tmp/sortshim:$PATH
on 2026-10-19 tank/fs
PATH=${PATH#"$tmp/sortshim:"}
check_rc 1 "sort failing: exit 1"
check_not_in "$(cat "$ZFS_LOG")" "destroy" "sort failing: nothing destroyed"

# -g: a last run 6 days back is caught up by default; 7 days back is not,
# which leaves the gap's expiries and says which days.
# 2026-10-12 (Mon) is the last run before 10-18 and 10-19; 10-06 and
# 10-07 are weekdays whose week ran out in the gap.
pool 2026-10-06 2026-10-07 2026-10-11 2026-10-12
on 2026-10-18 tank/fs
check_rc 0 "-g default, a 6-day gap: succeeds"
check_not_in "$err" "not caught up" "-g default, a 6-day gap: no warning"
check_eq "$(state)" "2026-10-11 2026-10-12 2026-10-18 " \
    "-g default, a 6-day gap: caught up, the last run kept"
pool 2026-10-06 2026-10-07 2026-10-11 2026-10-12
on 2026-10-19 tank/fs
check_rc 0 "-g default, a 7-day gap: succeeds"
check_in "$err" "last run 2026-10-12 is 7 days back, more than -g 6: expiries due 2026-10-13 to 2026-10-18 not caught up" \
    "-g default, a 7-day gap: the days left named"
check_eq "$(state)" "2026-10-06 2026-10-07 2026-10-11 2026-10-19 " \
    "-g default, a 7-day gap: only yesterday's share done"

# Run twice the same day, a catch-up destroys nothing more the second
# time: the last run, at most 6 days back, is never one it destroys.
pool 2026-10-06 2026-10-07 2026-10-11 2026-10-12
on 2026-10-18 tank/fs
on 2026-10-18 tank/fs
check_eq "$(state)" "2026-10-11 2026-10-12 2026-10-18 " \
    "run twice: the second destroys nothing more"

# -g 0: a daily run as before, with no warning; a gap is not caught up.
pool 2026-10-11 2026-10-12 2026-10-18
on 2026-10-19 -g 0 tank/fs
check_rc 0 "-g 0, a daily run: succeeds"
check_eq "$err" "" "-g 0, a daily run: no warning"
check_eq "$(state)" "2026-10-11 2026-10-18 2026-10-19 " "-g 0, a daily run: last week's weekday gone"
pool 2026-10-05 2026-10-11 2026-10-17
on 2026-10-19 -g 0 tank/fs
check_in "$err" "more than -g 0" "-g 0, a 2-day gap: warned"
check_eq "$(state)" "2026-10-05 2026-10-11 2026-10-17 2026-10-19 " \
    "-g 0, a 2-day gap: not caught up"

# A date far ahead, mistyped or a clock gone wrong, reads as a long gap:
# nothing older than that day's own share is destroyed.
pool 2026-04-19 2026-10-05 2026-10-11 2026-10-12
on 2027-10-19 tank/fs
check_in "$err" "more than -g 6" "a date a year ahead: warned"
check_eq "$(state)" "2026-04-19 2026-10-05 2026-10-11 2026-10-12 2027-10-19 " \
    "a date a year ahead: none of the older snapshots destroyed"

# -g is 0 to 6: above, a run could destroy the snapshot it counts from,
# and a second run would count from an older one.
for g in x -1 '' 1.5 7 30 99999999999999999999; do
    pool 2026-10-12
    on 2026-10-19 -g "$g" tank/fs
    check_rc 2 "-g [$g]: a usage error"
    check_eq "$(cat "$ZFS_LOG")" "" "-g [$g]: touches nothing"
done
pool 2026-10-06 2026-10-12
on 2026-10-18 -g 006 tank/fs
check_eq "$(state)" "2026-10-12 2026-10-18 " "-g 006: read as decimal 6"

# -p prunes only: what the day expires goes, and no snapshot is taken,
# since one named after that day would hold today's data.
pool 2026-04-19 2026-10-12
on 2026-10-20 -p 2026-10-19 tank/fs
check_rc 0 "-p: succeeds"
check_eq "$(state)" "" "-p: the day's expiries done, no snapshot taken"
check_not_in "$(cat "$ZFS_LOG")" "snapshot" "-p: no zfs snapshot run"

# -p replaying a missed 10-17: its last run is 10-16, so 10-10 goes and
# 10-09, the 10-16 run's to expire, is left as that run left it.
pool 2026-10-09 2026-10-10 2026-10-16 2026-10-18
on 2026-10-18 -v -p 2026-10-17 tank/fs
check_eq "$(state)" "2026-10-09 2026-10-16 2026-10-18 " \
    "-p, a missed day replayed: its share expired, nothing created"
check_not_in "$err" "creating" "-p, a missed day replayed: says nothing of a snapshot"

# Whether a snapshot due exists is read from the dataset's listing, not
# asked of zfs one snapshot at a time, where a failing call would pass
# for "none to destroy" and leave it for ever.
pool 2026-10-12 2026-10-18
export ZFS_FAIL="list -H -t snapshot -o name -- tank/fs@2026-10-12"
on 2026-10-19 tank/fs
unset ZFS_FAIL
check_rc 0 "a one-snapshot check failing: no matter"
check_eq "$(state)" "2026-10-18 2026-10-19 " \
    "a one-snapshot check failing: the snapshot due still destroyed"

# -v says what is created and destroyed; -vv adds the commands; a run
# without -v says nothing.
pool 2026-10-12 2026-10-18
on 2026-10-19 tank/fs
check_eq "$err" "" "no -v: silent"
pool 2026-10-12 2026-10-18
on 2026-10-19 -v tank/fs
check_in "$err" "creating tank/fs@2026-10-19" "-v: the snapshot created"
check_in "$err" "destroying tank/fs@2026-10-12" "-v: the snapshot destroyed"
check_not_in "$err" "running: zfs" "-v: not the commands"
pool 2026-10-12 2026-10-18
on 2026-10-19 -vv tank/fs
check_in "$err" "running: zfs destroy -- tank/fs@2026-10-12" "-vv: the commands"

# Past -g, the six-month walk restarts from yesterday too: 04-19 is
# today's six-month date and goes; 04-15, the gap's, stays.
pool 2026-04-15 2026-04-19 2026-10-12
on 2026-10-19 tank/fs
check_eq "$(state)" "2026-04-15 2026-10-19 " \
    "past -g: only yesterday's six-month share expired"

# -r snapshots the descendants with the dataset.
pool 2026-10-12
printf 'tank/fs/child\ntank/fs/child@2026-10-12\n' >> "$ZFS_STATE"
on 2026-10-19 -r tank/fs
check_in "$(cat "$ZFS_STATE")" "tank/fs/child@2026-10-19" "-r: the child snapshotted"
check_not_in "$(cat "$ZFS_STATE")" "tank/fs/child@2026-10-12" "-r: the child's expiry with its parent's"

# zfs is reached through the tests' stand-in first.
pool
export ZFS_PATH_SEEN="$tmp/path-seen"
on 2026-10-19 tank/fs
unset ZFS_PATH_SEEN
check_eq "$(cut -d: -f1 < "$tmp/path-seen")" "$fakes" \
    "PATH: the stand-in still first when zfs runs"

finish
