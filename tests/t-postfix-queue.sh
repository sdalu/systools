#!/bin/sh
# postfix-queue: the line protocol telegraf reads, byte for byte as the
# telegraf exec helper it replaces printed it, zeros for empty queues; a
# failing postqueue or jq prints nothing and fails; the usage.
# shellcheck source=tests/lib.sh
. "$(dirname -- "$0")/lib.sh"

# A listing in the form postqueue(1) documents for -j: one object per
# message, written by hand, not recorded.
cat > "$tmp/queue.json" <<'EOF'
{"queue_name": "deferred", "queue_id": "4Bk2Xn0Rj7z1", "arrival_time": 1766390000, "message_size": 2097, "forced_expire": false, "sender": "alice@example.org", "recipients": [{"address": "bob@example.net", "delay_reason": "connect to mx.example.net[192.0.2.25]:25: Connection timed out"}]}
{"queue_name": "active", "queue_id": "4Bk2Xp1Tq3y2", "arrival_time": 1766399990, "message_size": 1456, "forced_expire": false, "sender": "carol@example.org", "recipients": [{"address": "dave@example.com"}]}
{"queue_name": "deferred", "queue_id": "4Bk2Xq2Vw5x3", "arrival_time": 1766391000, "message_size": 5120, "forced_expire": false, "sender": "", "recipients": [{"address": "eve@example.com", "delay_reason": "host mx.example.com[192.0.2.26] said: 450 4.2.0 greylisted"}]}
{"queue_name": "hold", "queue_id": "4Bk2Xr3Xy7w4", "arrival_time": 1766380000, "message_size": 880, "forced_expire": false, "sender": "frank@example.org", "recipients": [{"address": "grace@example.com"}]}
{"queue_name": "deferred", "queue_id": "4Bk2Xs4Za9v5", "arrival_time": 1766392000, "message_size": 3333, "forced_expire": true, "sender": "alice@example.org", "recipients": [{"address": "heidi@example.net", "delay_reason": "delivery temporarily suspended"}]}
EOF

today='postfix_queue,queue=maildrop length=0i
postfix_queue,queue=incoming length=0i
postfix_queue,queue=active length=1i
postfix_queue,queue=deferred length=3i
postfix_queue,queue=hold length=1i'
zeros='postfix_queue,queue=maildrop length=0i
postfix_queue,queue=incoming length=0i
postfix_queue,queue=active length=0i
postfix_queue,queue=deferred length=0i
postfix_queue,queue=hold length=0i'

export POSTQUEUE_JSON="$tmp/queue.json"
run postfix-queue
check_rc 0 "a listing: succeeds"
check_eq "$out" "$today" "the output of today's helper, byte for byte"
check_eq "$err" "" "nothing on stderr"

unset POSTQUEUE_JSON
run postfix-queue
check_rc 0 "an empty queue: succeeds"
check_eq "$out" "$zeros" "an empty queue: a zero for each of the five"

# --- failures: no zero for a queue that was not read -----------------------

export POSTQUEUE_JSON="$tmp/queue.json" POSTQUEUE_EXIT=75
run postfix-queue
check_rc 1 "postqueue fails: exit 1"
check_eq "$out" "" "postqueue fails: no line, no zero"
check_in "$err" "cannot list the queue" "postqueue fails: said on stderr"
check_in "$err" "mail system is down" "postqueue fails: its own message kept"

export POSTQUEUE_PARTIAL="$tmp/queue.json"
run postfix-queue
check_rc 1 "postqueue fails after a partial listing: exit 1"
check_eq "$out" "" "postqueue fails after a partial listing: no line"
unset POSTQUEUE_EXIT POSTQUEUE_PARTIAL

export JQ_EXIT=5
run postfix-queue
check_rc 1 "jq fails: exit 1"
check_eq "$out" "" "jq fails: no line, no zero"
check_in "$err" "cannot read the queue listing" "jq fails: said on stderr"
unset JQ_EXIT POSTQUEUE_JSON

# --- usage ------------------------------------------------------------------

run postfix-queue -h
check_rc 0 "-h: exit 0"
check_eq "$out" "usage: postfix-queue" "-h: the usage"
run postfix-queue extra
check_rc 2 "an argument: exit 2"
check_eq "$out" "" "an argument: no line"
run postfix-queue -x
check_rc 2 "an unknown option: exit 2"

finish
