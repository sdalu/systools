#!/bin/sh
# mail-reports: deliver, replay, status, influxdb and schema against a stand-in
# mysql2 (tests/mysql2.rb) holding the tool's own schema, with synthetic
# reports (tests/data/mail-reports: DMARC as zip, gzip and plain XML,
# DMARCbis, TLS-RPT as gzip and plain JSON) -- the trust placed in the
# topmost Authentication-Results alone, the allow list, the refusals
# (each checked to have loaded nothing), the database down and replay,
# the lock, exit 75 before the spool write, and the counts.
# With $MAIL_REPORTS_REAL_FIXTURES naming a directory, each *.eml in it
# is delivered too, under the authserv-id $MAIL_REPORTS_REAL_AUTHSERV_ID
# (the verifier those messages passed through), and its outcome and
# counts printed.
# shellcheck source=tests/lib.sh
. "$(dirname -- "$0")/lib.sh"

if ! ruby_has mail zip rexml/document; then
    pass "skipped: no ruby 3.4 with mail, rubyzip and rexml here"
    finish
    exit
fi

data=$top/tests/data/mail-reports
RUBYLIB=$top/tests${RUBYLIB:+:$RUBYLIB}
MYSQL2_STUB_DB=$tmp/db.json
MYSQL2_STUB_SCHEMA=$tmp/schema.sql
LOGGER_LOG=$tmp/syslog
export RUBYLIB MYSQL2_STUB_DB MYSQL2_STUB_SCHEMA LOGGER_LOG
unset MYSQL2_STUB_DOWN

spool=$tmp/spool
conf=$tmp/mail-reports.conf
printf '[client]\nuser = reports\n' > "$tmp/my.cnf"

authserv=mx.example.com

# config [LINE...] — the configuration, with LINEs added.
config() {
    {
        printf 'spool = %s\ncredentials = %s\n' "$spool" "$tmp/my.cnf"
        printf '# the verifier of this host\nauthserv_id = %s\n' "$authserv"
        for line; do printf '%s\n' "$line"; done
    } > "$conf"
}

# fresh — an empty spool and database, the plain configuration.
fresh() {
    rm -rf -- "$spool" "$MYSQL2_STUB_DB" "$MYSQL2_STUB_DB.log"
    mkdir -p "$spool"
    config
}

# The verdict of this host's verifier, folded as it writes it.
ours='Authentication-Results: mx.example.com;'
pass_org='	dkim=pass (2048-bit key) header.d=example.org header.i=@example.org header.b=AbCdEfGh'
fail_org='	dkim=fail (2048-bit key) header.d=example.org header.i=@example.org'

# deliver FIXTURE [HEADER-LINE...] — deliver the fixture with HEADER-LINEs
# on top of its header, the log emptied first.
deliver() {
    fixture=$1
    shift
    {
        for line; do printf '%s\r\n' "$line"; done
        cat -- "$data/$fixture"
    } > "$tmp/msg"
    : > "$LOGGER_LOG"
    run mail-reports -c "$conf" deliver < "$tmp/msg"
}

# trusted FIXTURE — deliver it signed by example.org, as this host saw it.
trusted() {
    deliver "$1" "$ours" "$pass_org"
}

# spooled DIR — how many messages the spool's DIR holds.
spooled() {
    sn=0
    for sf in "$spool/$1"/*; do
        [ -e "$sf" ] && sn=$((sn + 1))
    done
    printf '%s\n' "$sn"
}

# rows TABLE — the rows the stand-in database holds in TABLE.
rows() {
    # shellcheck disable=SC2016  # Ruby, not shell
    ruby -rjson -e 'db = File.exist?(ARGV[0]) ? JSON.parse(File.read(ARGV[0])) : {}
        puts((db[ARGV[1]] || []).size)' "$MYSQL2_STUB_DB" "$1"
}

# column TABLE NAME — the values of TABLE's column NAME, comma separated.
column() {
    # shellcheck disable=SC2016  # Ruby, not shell
    ruby -rjson -e 'db = JSON.parse(File.read(ARGV[0]))
        puts db[ARGV[1]].map { it[ARGV[2]].to_s }.join(",")' \
        "$MYSQL2_STUB_DB" "$1" "$2"
}

# all_rows — every table's row count, one line, to show nothing changed.
all_rows() {
    printf '%s ' "$(rows dmarc_report)" "$(rows dmarc_record)" \
        "$(rows tlsrpt_report)" "$(rows tlsrpt_policy)" "$(rows tlsrpt_failure)"
}

# --- schema ----------------------------------------------------------------

run mail-reports schema
check_rc 0 "schema: succeeds, with no configuration"
check_in "$out" "CREATE DATABASE IF NOT EXISTS mailreports" "schema: the database"
check_in "$out" "-- GRANT INSERT, SELECT ON mailreports.* TO" \
    "schema: the tool's grant, as a comment"
check_in "$out" "-- GRANT SELECT ON mailreports.* TO 'grafana'" \
    "schema: Grafana's grant, as a comment"
check_in "$out" "UNIQUE KEY report (org_name, report_id, policy_domain)" \
    "schema: a DMARC report is unique by reporter, id and domain"
check_in "$out" "UNIQUE KEY report (organization_name, report_id)" \
    "schema: a TLS-RPT report is unique by reporter and id"
printf '%s\n' "$out" > "$MYSQL2_STUB_SCHEMA"

# --- loading ---------------------------------------------------------------

fresh
trusted dmarc-zip.eml
check_rc 0 "deliver, DMARC in a zip: exit 0"
check_eq "$(spooled 'done') $(spooled new) $(spooled tmp)" "1 0 0" \
    "deliver: the message ends in done/, nothing left in new/ or tmp/"
check_eq "$(rows dmarc_report) $(rows dmarc_record)" "1 2" \
    "deliver: one report row, one row per record"
check_eq "$(column dmarc_record source_ip)" "192.0.2.94,2001:db8::25" \
    "deliver: the records' source addresses, IPv4 and IPv6"
check_eq "$(column dmarc_report date_begin) $(column dmarc_report date_end)" \
    "2012-04-28 00:00:00 2012-04-28 23:59:59" "deliver: the dates, in UTC"
check_eq "$(column dmarc_record envelope_to)" ",example.org" \
    "deliver: an identifier absent is NULL"
check_in "$(column dmarc_record auth_results)" '"selector":"s1"' \
    "deliver: the auth results, as JSON"
check_in "$(cat "$MYSQL2_STUB_DB.log")" \
    "default_file=$tmp/my.cnf default_group=client" \
    "deliver: the credentials file, its [client] group"
log=$(cat "$LOGGER_LOG")
check_in "$log" "-p mail.info -t mail-reports " "deliver: logged, mail.info"
check_in "$log" ': loaded: dmarc from "example.org" id "9391651994964116463"' \
    "deliver: the log names the outcome, the reporter and the report"
check_eq "$(grep -c . "$LOGGER_LOG")" 1 "deliver: one log line per message"
check_not_in "$log" "AbCdEfGh" "deliver: no header value in the log"
check_not_in "$log" "Report-ID" "deliver: not the subject either"

trusted dmarc-gz.eml
check_rc 0 "deliver, DMARC gzip, a single-part message: exit 0"
check_eq "$(spooled 'done') $(rows dmarc_report) $(rows dmarc_record)" "2 2 4" \
    "deliver, gzip: loaded"

trusted dmarcbis.eml
check_rc 0 "deliver, DMARCbis in plain XML: exit 0"
check_eq "$(spooled 'done') $(rows dmarc_report)" "3 3" \
    "deliver, DMARCbis: loaded, its namespace and new elements passed by"
check_eq "$(column dmarc_report policy_np)" ",,reject" "deliver, DMARCbis: np"

trusted tlsrpt.eml
check_rc 0 "deliver, TLS-RPT gzip: exit 0"
check_eq "$(rows tlsrpt_report) $(rows tlsrpt_policy) $(rows tlsrpt_failure)" \
    "1 1 3" "deliver, TLS-RPT: a report, its policy, its failure details"
check_eq "$(column tlsrpt_policy mx_host)" '["*.mail.example.com"]' \
    "deliver, TLS-RPT: the MX host list"
check_eq "$(column tlsrpt_policy successful) $(column tlsrpt_policy failed)" \
    "5326 303" "deliver, TLS-RPT: the session counts"
check_eq "$(column tlsrpt_failure sending_mta_ip)" \
    "2001:db8:abcd:12::1,2001:db8:abcd:13::1,192.0.2.62" \
    "deliver, TLS-RPT: the sending addresses"
check_eq "$(column tlsrpt_report date_begin)" "2016-04-01 00:00:00" \
    "deliver, TLS-RPT: the date, in UTC"
check_in "$(cat "$LOGGER_LOG")" \
    'tlsrpt from "Example Net" id "5065427c-23d3-47ca-b6e0-946ea0e8c4be"' \
    "deliver, TLS-RPT: logged with its reporter and id"

trusted two-reports.eml
check_rc 0 "deliver, two reports in one message: exit 0"
check_eq "$(rows dmarc_report) $(rows tlsrpt_report)" "4 2" \
    "deliver, two reports: each loaded"
check_in "$(cat "$LOGGER_LOG")" \
    'dmarc from "example.org" id "two-0001"; tlsrpt from "Example Org" id "two-0002"' \
    "deliver, two reports: both on the one line"

# --- duplicates ------------------------------------------------------------

before=$(all_rows)
trusted dmarc-zip.eml
check_rc 0 "duplicate: exit 0"
check_eq "$(spooled duplicate) $(spooled 'done')" "1 5" \
    "duplicate: the message goes to duplicate/"
check_eq "$(all_rows)" "$before" "duplicate: nothing loaded, no record row"
check_in "$(cat "$LOGGER_LOG")" ': duplicate: dmarc from "example.org"' \
    "duplicate: logged"
trusted two-reports.eml
check_eq "$(spooled duplicate) $(all_rows)" "2 $before" \
    "duplicate: a message whose every report is one"

# --- trust -----------------------------------------------------------------

fresh
deliver dmarc-zip.eml
check_rc 0 "unlisted, no Authentication-Results: exit 0"
check_eq "$(spooled unlisted) $(spooled 'done') $(all_rows)" "1 0 0 0 0 0 0 " \
    "unlisted, no Authentication-Results: unlisted/, nothing loaded"
check_in "$(cat "$LOGGER_LOG")" "unlisted: no Authentication-Results" \
    "unlisted: the reason, logged"

deliver dmarc-zip.eml "$ours" "$fail_org" "$ours" "$pass_org"
check_rc 0 "forged, a lower header of ours passing: exit 0"
check_eq "$(spooled unlisted) $(all_rows)" "2 0 0 0 0 0 " \
    "forged: only the topmost header counts, its dkim=fail"
check_in "$(cat "$LOGGER_LOG")" "unlisted: no dkim=pass" "forged: logged"

deliver dmarc-zip.eml 'Authentication-Results: mx.example.net;' "$pass_org" \
    "$ours" "$fail_org"
check_rc 0 "forged, another authserv-id on top: exit 0"
check_eq "$(spooled unlisted) $(all_rows)" "3 0 0 0 0 0 " \
    "forged: a topmost header from another server is not read"
check_in "$(cat "$LOGGER_LOG")" "not from authserv_id" \
    "forged, another authserv-id: logged"

# The verifier adds no field to a message it saw no signature on: one the
# sender wrote sits below the Received this host's server added.
received='Received: from mail.example.org (mail.example.org [192.0.2.25]) by mx.example.com'
deliver dmarc-zip.eml "$received" "$ours" "$pass_org"
check_rc 0 "forged, ours below the first Received: exit 0"
check_eq "$(spooled unlisted) $(all_rows)" "4 0 0 0 0 0 " \
    "forged: a field below the first Received is not read"
check_in "$(cat "$LOGGER_LOG")" \
    "unlisted: no Authentication-Results above the first Received" \
    "forged, below the first Received: logged"
deliver dmarc-zip.eml "$ours" "$pass_org" "$received"
check_eq "$(spooled 'done') $(rows dmarc_report)" "1 1" \
    "trust: ours above the first Received, loaded"
mv -- "$spool/done"/* "$spool/duplicate/"
rm -f -- "$MYSQL2_STUB_DB"
# The fields pipe(8) adds with flags=DRO sit above ours, and change nothing.
deliver dmarc-zip.eml 'Delivered-To: dmarc-reports@example.com' \
    'Return-Path: <dmarc@example.org>' \
    'X-Original-To: dmarc-reports@example.com' "$ours" "$pass_org" "$received"
check_eq "$(spooled 'done') $(rows dmarc_report)" "1 1" \
    "trust: Delivered-To, Return-Path and X-Original-To above ours, loaded"
mv -- "$spool/done"/* "$spool/duplicate/"
rm -f -- "$MYSQL2_STUB_DB"

deliver dmarc-zip.eml 'Authentication-Results: MX.Example.COM 1;' \
    '	dkim=pass (2048-bit key; unprotected) header.d=example.org'
check_eq "$(spooled 'done') $(rows dmarc_report)" "1 1" \
    "trust: the authserv-id in any case, a version, a comment holding a ;"

# --- the allow list ----------------------------------------------------------

fresh
config 'allow = example.net Example.COM'
trusted dmarc-zip.eml
check_rc 0 "allow, an unlisted reporter: exit 0"
check_eq "$(spooled unlisted) $(all_rows)" "1 0 0 0 0 0 " \
    "allow: a signature from another domain is unlisted"
check_in "$(cat "$LOGGER_LOG")" "no dkim=pass from a listed domain" \
    "allow: the reason, logged"
deliver dmarc-zip.eml "$ours" '	dkim=pass header.d=evilexample.com'
check_eq "$(spooled unlisted) $(all_rows)" "2 0 0 0 0 0 " \
    "allow: evilexample.com is not under example.com"
deliver dmarc-zip.eml "$ours" '	dkim=pass header.d=Reports.Example.NET.'
check_eq "$(spooled 'done') $(rows dmarc_report)" "1 1" \
    "allow: a subdomain of a listed one, in any case, loaded"

# --- refusals ----------------------------------------------------------------

fresh
# refused FIXTURE REASON NAME — the trusted fixture refused for REASON.
refused() {
    trusted "$1"
    check_rc 0 "$3: exit 0"
    check_eq "$(spooled failed) $(spooled 'done') $(all_rows)" \
        "$failed_before 0 0 0 0 0 0 " "$3: failed/, nothing loaded"
    check_in "$(cat "$LOGGER_LOG")" "-p mail.err -t mail-reports " \
        "$3: logged, mail.err"
    check_in "$(cat "$LOGGER_LOG")" ": failed: $2" "$3: the reason, logged"
}
failed_before=1
refused malformed.eml "malformed XML" "malformed XML"
failed_before=2
refused doctype.eml "XML with a DOCTYPE" "a DOCTYPE"
failed_before=3
refused zip-bomb.eml "zip bomb" "zip bomb"
failed_before=4
refused gzip-bomb.eml "zip bomb" "gzip bomb, inflated past max_size"
failed_before=5
refused zip-two.eml "zip of 2 entries" "a zip of two entries"
failed_before=6
refused unknown.eml "unknown attachment" "an unknown attachment"
config 'max_size = 1000'
failed_before=7
refused dmarcbis.eml "oversize" "a report over max_size"

# --- the database down -------------------------------------------------------

fresh
export MYSQL2_STUB_DOWN=1
trusted dmarc-zip.eml
check_rc 0 "database down: exit 0"
check_eq "$(spooled new) $(spooled 'done') $(spooled failed)" "1 0 0" \
    "database down: the message stays in new/"
check_in "$(cat "$LOGGER_LOG")" "left in new/: database unreachable" \
    "database down: logged"
deliver dmarc-gz.eml
check_eq "$(spooled unlisted) $(spooled new)" "1 1" \
    "database down: an unlisted message still settled"
trusted tlsrpt.eml
: > "$LOGGER_LOG"
run mail-reports -c "$conf" replay
check_rc 0 "replay, the database still down: exit 0"
check_eq "$(spooled new)" 2 "replay, still down: both left in new/"
check_eq "$(grep -c 'left in new/' "$LOGGER_LOG")" 2 \
    "replay, still down: a line for each"
unset MYSQL2_STUB_DOWN

# A connection lost mid-query is the database's fault, not the message's.
export MYSQL2_STUB_LOST=1
: > "$LOGGER_LOG"
run mail-reports -c "$conf" replay
check_rc 0 "replay, the connection lost mid-query: exit 0"
check_eq "$(spooled new) $(spooled failed) $(all_rows)" "2 0 0 0 0 0 0 " \
    "connection lost: both left in new/, nothing loaded"
check_eq "$(grep -c 'left in new/' "$LOGGER_LOG")" 2 \
    "connection lost: a line for each, the second not tried again"
unset MYSQL2_STUB_LOST

# The lock: a message another run holds is left to it.
# shellcheck disable=SC2016  # Ruby, not shell
ruby -e 'f = File.open(ARGV[0]); f.flock(File::LOCK_EX); File.write(ARGV[1], "")
    sleep 0.1 while File.exist?(ARGV[1])' \
    "$(for f in "$spool/new"/*; do printf '%s\n' "$f"; done | head -n 1)" \
    "$tmp/locked" &
holder=$!
n=0
while [ ! -e "$tmp/locked" ] && [ "$n" -lt 100 ]; do
    n=$((n + 1))
    sleep 0.1
done
run mail-reports -c "$conf" replay
check_eq "$(spooled new) $(spooled 'done')" "1 1" \
    "replay: a message locked by another run is left alone"
rm -f -- "$tmp/locked"
wait "$holder"

run mail-reports -c "$conf" replay
check_rc 0 "replay: exit 0"
check_eq "$(spooled new) $(spooled 'done')" "0 2" "replay: loads what is pending"
check_eq "$(rows dmarc_report) $(rows tlsrpt_report)" "1 1" \
    "replay: the reports loaded once each"
run mail-reports -c "$conf" replay
check_eq "$(spooled 'done') $(spooled duplicate) $(rows dmarc_report)" "2 0 1" \
    "replay, nothing pending: nothing done"

# --- status ------------------------------------------------------------------

trusted dmarc-zip.eml
trusted unknown.eml
run mail-reports -c "$conf" influxdb
check_rc 0 "influxdb: exit 0"
check_eq "$out" \
    "mail_reports pending=0i,loaded=2i,duplicate=1i,failed=1i,unlisted=1i" \
    "influxdb: the counts, line protocol"

# Two messages waiting, received at known times, one named otherwise and
# one whose stamp is no date.  The names are UTC; the times shown, local
# (POSIX TZ CET-1 is UTC+1, with no zoneinfo needed).
TZ=CET-1
export TZ
: > "$spool/new/20120428T101500Z.1.0a0b0c0d"
: > "$spool/new/20120429T080000Z.2.0a0b0c0d"
: > "$spool/new/stray"
: > "$spool/new/20121399T000000Z.4.0a0b0c0d"
: > "$spool/done/20380101T000000Z.3.0a0b0c0d"
run mail-reports -c "$conf" status
check_rc 0 "status: exit 0, a stamp that is no date passed over"
check_in "$out" "spool      $spool" "status: the spool named"
check_in "$out" "pending    4      oldest 2012-04-28 11:15" \
    "status: the messages waiting, and the oldest received, in local time"
check_in "$out" "loaded     3      newest 2038-01-01 01:00" \
    "status: the messages loaded, and the newest received, in local time"
check_in "$out" "unlisted   1      newest " "status: unlisted, with its newest"
check_in "$out" "database   answers" "status: the database answers"
export MYSQL2_STUB_DOWN=1
run mail-reports -c "$conf" status
check_rc 1 "status, the database down: exit 1"
check_in "$out" "database   does not answer: " "status, the database down: said so"
check_in "$out" "pending    4" "status, the database down: the counts still shown"
unset MYSQL2_STUB_DOWN TZ
rm -f -- "$spool/new/"* "$spool/done/20380101T000000Z.3.0a0b0c0d"

rm -rf -- "$spool/failed"
for command in influxdb status; do
    run mail-reports -c "$conf" "$command"
    check_rc 1 "$command, a directory missing: exit 1"
    check_eq "$out" "" "$command, a directory missing: prints nothing, not a zero"
done

# --- before the spool write: exit 75 -----------------------------------------

fresh
mkdir -p "$tmp/ro"
config
sed "s|^spool = .*|spool = $tmp/ro|" "$conf" > "$tmp/ro.conf"
chmod 555 "$tmp/ro"
if [ -w "$tmp/ro" ]; then
    pass "skipped: a read-only directory is writable here (root)"
else
    : > "$LOGGER_LOG"
    run mail-reports -c "$tmp/ro.conf" deliver < "$data/dmarc-zip.eml"
    check_rc 75 "deliver, the spool not writable: exit 75"
    check_in "$err" "Permission denied" "deliver, not writable: said why"
fi
chmod 755 "$tmp/ro"
sed "s|^spool = .*|spool = $tmp/nowhere|" "$conf" > "$tmp/nowhere.conf"
run mail-reports -c "$tmp/nowhere.conf" deliver < "$data/dmarc-zip.eml"
check_rc 75 "deliver, no spool directory: exit 75"
run mail-reports -c "$tmp/absent.conf" deliver < "$data/dmarc-zip.eml"
check_rc 75 "deliver, no configuration: exit 75"
printf 'colour = blue\n' >> "$conf"
run mail-reports -c "$conf" deliver < "$data/dmarc-zip.eml"
check_rc 75 "deliver, an unknown key: exit 75"
check_in "$err" "unknown key colour" "deliver, an unknown key: named"
check_eq "$(spooled new) $(spooled 'done') $(spooled tmp)" "0 0 0" \
    "deliver, a bad configuration: nothing spooled"
run mail-reports -c "$conf" replay
check_rc 1 "replay, an unknown key: exit 1"
run mail-reports -x -c "$conf" deliver < "$data/dmarc-zip.eml"
check_rc 75 "deliver, a usage error: exit 75, never a bounce"
run mail-reports -c "$conf" deliver extra < "$data/dmarc-zip.eml"
check_rc 75 "deliver, an argument too many: exit 75"
run mail-reports frobnicate
check_rc 2 "an unknown command: exit 2"

config 'max_size = 0'
run mail-reports -c "$conf" replay
check_in "$err" "max_size: not a positive number" "configuration: max_size checked"
printf 'spool = %s\ncredentials = %s\n' "$spool" "$tmp/my.cnf" > "$conf"
run mail-reports -c "$conf" replay
check_in "$err" "no authserv_id" "configuration: a required key missing, named"
printf 'spool = %s\nauthserv_id = x\n' "$spool" > "$conf"
run mail-reports -c "$conf" replay
check_rc 1 "configuration: no login at all, exit 1"
check_in "$err" "no credentials or db_user" \
    "configuration: no login at all, refused"
config "credentials = $tmp/my.cnf"
run mail-reports -c "$conf" replay
check_in "$err" "credentials given twice" "configuration: a key twice, refused"
config 'allow ='
run mail-reports -c "$conf" replay
check_in "$err" "not key = value" "configuration: an empty value, refused"

# --- the login in the configuration ----------------------------------------

# A unix_socket login has no password, so no option file: db_user alone.
fresh
{
    printf 'spool = %s\nauthserv_id = %s\n' "$spool" "$authserv"
    printf 'db_user = mail-reports\ndb_socket = %s\n' "$tmp/mysql.sock"
} > "$conf"
trusted dmarc-zip.eml
check_rc 0 "db_user: deliver with no option file, exit 0"
check_eq "$(spooled 'done') $(rows dmarc_report)" "1 1" "db_user: the report loaded"
log=$(cat "$MYSQL2_STUB_DB.log")
check_in "$log" 'username: "mail-reports"' "db_user: the user given to the client"
check_in "$log" "socket: \"$tmp/mysql.sock\"" "db_user: db_socket given to the client"
check_in "$log" "connect default_file= default_group= " \
    "db_user: no option file, no group"

# Both: the file still read, the db_ keys passed to override it.
fresh
config 'db_user = mail-reports'
trusted dmarc-zip.eml
check_eq "$(spooled 'done')" "1" "credentials and db_user: the report loaded"
log=$(cat "$MYSQL2_STUB_DB.log")
check_in "$log" "default_file=$tmp/my.cnf default_group=client" \
    "credentials and db_user: the file read"
check_in "$log" 'username: "mail-reports"' "credentials and db_user: the user given"
check_not_in "$log" "socket:" "credentials and db_user: no socket unless named"

# --- real reports, when given -------------------------------------------------

# Delivered from where they are, against the stand-in, into this test's
# own spool; nothing of them is kept once the test ends.
if [ -n "${MAIL_REPORTS_REAL_FIXTURES-}" ]; then
    # A real message carries the id of the verifier it passed through, not
    # this suite's: a run without it would find every message unlisted.
    authserv=${MAIL_REPORTS_REAL_AUTHSERV_ID:?the authserv-id of the real fixtures}
    fresh
    for f in "$MAIL_REPORTS_REAL_FIXTURES"/*.eml; do
        [ -e "$f" ] || continue
        reports=$(($(rows dmarc_report) + $(rows tlsrpt_report)))
        records=$(($(rows dmarc_record) + $(rows tlsrpt_policy)))
        : > "$LOGGER_LOG"
        run mail-reports -c "$conf" deliver < "$f"
        check_rc 0 "real ${f##*/}: exit 0"
        # The outcome, and a refusal's reason; not the reporters.
        outcome=$(sed -e 's/^-p [a-z.]* -t mail-reports [^:]*: //' \
            -e 's/: [a-z]* from ".*//' "$LOGGER_LOG")
        printf '# real %s: %s; %s reports, %s DMARC records or TLS-RPT policies\n' \
            "${f##*/}" "$outcome" \
            "$(($(rows dmarc_report) + $(rows tlsrpt_report) - reports))" \
            "$(($(rows dmarc_record) + $(rows tlsrpt_policy) - records))"
    done
fi

finish
