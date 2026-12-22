#!/bin/sh
# where-am-i: the place for an associated SSID from the configuration,
# unknown otherwise, on FreeBSD (real ifconfig output in tests/data/) and
# on Linux (iw, else wpa_cli, over a sysfs tree), the interface chosen,
# the wired facts -v reports, the place the wire gives without a Wi-Fi
# one (gateway MAC, lagg or bond port, route interface), and the refusals.
# shellcheck source=tests/lib.sh
. "$(dirname -- "$0")/lib.sh"

data=$top/tests/data
export IFCONFIG_DIR="$tmp/ifconfig" ROUTE_LOG="$tmp/route.log" \
    IP_LOG="$tmp/ip.log" IW_DIR="$tmp/iw" IW_LOG="$tmp/iw.log" \
    WPA_DIR="$tmp/wpa" WPA_LOG="$tmp/wpa.log" SYSFS="$tmp/sys" \
    XDG_CONFIG_HOME="$tmp/config" FAKE_UNAME=FreeBSD
unset WHERE_AM_I_CONFIG ROUTE_OUTPUT IP_OUTPUT
mkdir -p "$IFCONFIG_DIR" "$IW_DIR" "$WPA_DIR" "$XDG_CONFIG_HOME"
conf=$XDG_CONFIG_HOME/where-am-i
cat -- "$data/ifconfig-wlan0.txt" > "$IFCONFIG_DIR/wlan0"
printf 'wlan0\n' > "$IFCONFIG_DIR/group.wlan"
printf '%s\n' '# place  ssid' '' 'home rezo_zero' 'work  eduroam' \
    'cafe Café Wi Fi  ' 'rezo  rezo' > "$conf"

wai() {
    : > "$ROUTE_LOG"
    : > "$IP_LOG"
    : > "$IW_LOG"
    : > "$WPA_LOG"
    run where-am-i "$@"
}
# ssid NAME — wlan0 associated with NAME
ssid() {
    sed "s/^\([[:space:]]*ssid \)rezo_zero /\1$1 /" "$data/ifconfig-wlan0.txt" \
        > "$IFCONFIG_DIR/wlan0"
}

wai
check_rc 0 "FreeBSD, a known SSID: exit 0"
check_eq "$out" home "FreeBSD, a known SSID: its place"
check_eq "$err" "" "FreeBSD: nothing on stderr without -v"
check_eq "$(cat "$ROUTE_LOG")" "" "without -v: no wired facts gathered"
ssid eduroam
wai
check_eq "$out" work "FreeBSD: another place"
ssid 'Café Wi Fi'
wai
check_eq "$out" cafe "an SSID with spaces, trailing blanks in the configuration"
ssid rezo_zero_5G
wai
check_rc 1 "an SSID not configured: exit 1"
check_eq "$out" unknown "an SSID not configured: unknown, no prefix match"
# ifconfig quotes an SSID with a space, and prints one it cannot show
# in the locale (a byte outside ASCII where it is not UTF-8) in hex.
ssid '"Café Wi Fi"'
wai
check_eq "$out" cafe "FreeBSD, an SSID with a space: its quotes are not part of it"
ssid 0x436166c3a9205769204669
wai
check_eq "$out" cafe "FreeBSD, an SSID in hex: matched once decoded"
printf 'hex 0x4142\n' >> "$conf"
ssid 0x4142
wai
check_eq "$out" hex "FreeBSD, an SSID that looks like hex: matched as written"
sed '/^hex /d' "$conf" > "$conf.new" && mv -- "$conf.new" "$conf"

sed 's/status: associated/status: no carrier/' "$data/ifconfig-wlan0.txt" \
    > "$IFCONFIG_DIR/wlan0"
wai
check_rc 1 "not associated: exit 1"
check_eq "$out" unknown "not associated: a known SSID is not trusted"

printf 'wlan0\nwlan1\n' > "$IFCONFIG_DIR/group.wlan"
cat -- "$data/ifconfig-wlan0.txt" > "$IFCONFIG_DIR/wlan1"
wai
check_eq "$out" home "the first associated member of the wlan group"
wai -i wlan0
check_eq "$out" unknown "-i: that interface only"
rm -f -- "$IFCONFIG_DIR/wlan1"
printf 'wlan0\n' > "$IFCONFIG_DIR/group.wlan"
cat -- "$data/ifconfig-wlan0.txt" > "$IFCONFIG_DIR/wlan0"
wai -i wlan9
check_rc 1 "-i, an interface that does not exist: exit 1"
: > "$IFCONFIG_DIR/group.wlan"
wai
check_eq "$out" unknown "no wireless interface: unknown"
printf 'wlan0\n' > "$IFCONFIG_DIR/group.wlan"

printf '#gone rezo_zero\n' > "$tmp/commented"
wai -c "$tmp/commented"
check_eq "$out" unknown "a commented-out line is not read"

wai -q
check_rc 0 "-q: exit 0"
check_eq "$out" "" "-q: nothing printed"

mv -- "$conf" "$tmp/elsewhere"
wai -v
check_eq "$out" unknown "no configuration: unknown"
check_in "$err" "no configuration in $conf" "no configuration: -v says where it looked"
wai -c "$tmp/elsewhere"
check_eq "$out" home "-c names the configuration"
export WHERE_AM_I_CONFIG="$tmp/elsewhere"
wai
check_eq "$out" home "\$WHERE_AM_I_CONFIG names it"
printf 'other rezo_zero\n' > "$tmp/third"
wai -c "$tmp/third"
unset WHERE_AM_I_CONFIG
check_eq "$out" other "-c before \$WHERE_AM_I_CONFIG"
mv -- "$tmp/elsewhere" "$conf"

ROUTE_OUTPUT=$(cat "$data/route-get-default.txt")
export ROUTE_OUTPUT
cat -- "$data/ifconfig-net0-lagg.txt" > "$IFCONFIG_DIR/net0"
wai -v
check_eq "$out" home "-v: the answer unchanged"
check_in "$err" "wifi: wlan0 associated with ssid rezo_zero: home" "-v: the SSID and its place"
check_in "$err" "wire: if=net0 ip=192.168.1.10 port=wlan0" \
    "-v, FreeBSD: the default route's interface, address and active lagg port"
check_in "$(cat "$ROUTE_LOG")" "-n get default" "-v, FreeBSD: route asked for the default"
unset ROUTE_OUTPUT
wai -v
check_in "$err" "wire: if=none ip=none port=none" "-v, no default route: none"

# The wire, once the Wi-Fi gives no place: net0 a lagg on its dock0
# port, the gateway's MAC in the ARP table (recorded, real).
sed 's/status: associated/status: no carrier/' "$data/ifconfig-wlan0.txt" \
    > "$IFCONFIG_DIR/wlan0"
sed 's/laggport: wlan0 flags=4<ACTIVE>/laggport: wlan0 flags=0<>\
	laggport: dock0 flags=4<ACTIVE>/' \
    "$data/ifconfig-net0-lagg.txt" > "$IFCONFIG_DIR/net0"
ROUTE_OUTPUT=$(cat "$data/route-get-default.txt")
ARP_OUTPUT=$(cat "$data/arp-gateway.txt")
export ROUTE_OUTPUT ARP_OUTPUT ARP_LOG="$tmp/arp.log"
: > "$ARP_LOG"
cp -- "$conf" "$tmp/wifi-only"
printf '%s\n' 'shop  gateway 64:9D:99:B1:4D:67' 'dock  interface dock0' \
    'lag   interface net0' 'quote ssid gateway rezo' >> "$conf"
wai -v
check_rc 0 "wire: the gateway's MAC known: exit 0"
check_eq "$out" shop "wire: the gateway's MAC gives the place, case aside"
check_in "$(cat "$ARP_LOG")" "-n 192.168.1.254" "wire: arp asked for the gateway"
check_in "$err" "gateway=192.168.1.254 mac=64:9d:99:b1:4d:67" \
    "wire, -v: the gateway and its MAC"
check_in "$err" "wire: gateway 192.168.1.254 at 64:9d:99:b1:4d:67: shop" \
    "wire, -v: what the place rests on"
unset ARP_OUTPUT
wai
check_eq "$out" dock "wire, no ARP entry: the active lagg port"
sed '/^dock /d' "$conf" > "$conf.new" && mv -- "$conf.new" "$conf"
wai
check_eq "$out" lag "wire, the port not configured: the route's interface"
cp -- "$tmp/wifi-only" "$conf"
wai
check_rc 1 "wire, nothing configured for it: exit 1"
check_eq "$out" unknown "wire, nothing configured for it: unknown"
printf 'quote ssid gateway rezo\n' >> "$conf"
ssid 'gateway rezo'
wai
check_eq "$out" quote "ssid names an SSID that starts with a keyword"
cp -- "$tmp/wifi-only" "$conf"
cat -- "$data/ifconfig-wlan0.txt" > "$IFCONFIG_DIR/wlan0"
cat -- "$data/ifconfig-net0-lagg.txt" > "$IFCONFIG_DIR/net0"
unset ROUTE_OUTPUT

# Linux: wlp2s0 is wireless, eth0 is not.
export FAKE_UNAME=Linux
mkdir -p "$SYSFS/class/net/wlp2s0/wireless" "$SYSFS/class/net/eth0"
printf '%s\n' 'Connected to 02:00:00:00:00:03 (on wlp2s0)' \
    '	SSID: eduroam' '	freq: 5180' > "$IW_DIR/wlp2s0"
wai
check_rc 0 "Linux, iw, a known SSID: exit 0"
check_eq "$out" work "Linux, iw: its place"
# iw escapes a byte outside printable ASCII, and a backslash, as \xNN.
printf '%s\n' 'Connected to 02:00:00:00:00:03 (on wlp2s0)' \
    '	SSID: Caf\xc3\xa9 Wi Fi' '	freq: 5180' > "$IW_DIR/wlp2s0"
wai
check_eq "$out" cafe "Linux, iw, an SSID with escaped bytes: matched once decoded"
printf 'tab Net\t5G\n' >> "$conf"
printf '%s\n' 'Connected to 02:00:00:00:00:03 (on wlp2s0)' \
    '	SSID: Net\x095G' '	freq: 5180' > "$IW_DIR/wlp2s0"
wai
check_eq "$out" tab "Linux, iw, an escaped byte before a digit: the digit stays apart"
sed '/^tab /d' "$conf" > "$conf.new" && mv -- "$conf.new" "$conf"
printf '%s\n' 'Connected to 02:00:00:00:00:03 (on wlp2s0)' \
    '	SSID: eduroam' '	freq: 5180' > "$IW_DIR/wlp2s0"
check_eq "$(cat "$IW_LOG")" "dev wlp2s0 link" "Linux: only the wireless interface asked"
rm -f -- "$IW_DIR/wlp2s0"
wai
check_rc 1 "Linux, iw, not connected: exit 1"
check_eq "$out" unknown "Linux, iw, not connected: unknown"
mkdir -p "$SYSFS/class/net/wlp3s0/wireless"
printf '%s\n' 'Connected to 02:00:00:00:00:04 (on wlp3s0)' \
    '	SSID: eduroam' > "$IW_DIR/wlp3s0"
wai
check_eq "$out" work "Linux: past one not connected to the next"
rm -rf -- "$SYSFS/class/net/wlp3s0" "$IW_DIR/wlp3s0"

mv -- "$SYSFS/class/net/wlp2s0/wireless" "$tmp/wireless"
wai
check_eq "$(cat "$IW_LOG")" "" "Linux, no wireless interface: iw not asked"
mv -- "$tmp/wireless" "$SYSFS/class/net/wlp2s0/wireless"

export IP_OUTPUT='192.0.2.1 via 192.168.1.254 dev bond0 src 192.168.1.20 uid 1000'
mkdir -p "$SYSFS/class/net/bond0/bonding"
printf 'eth0\n' > "$SYSFS/class/net/bond0/bonding/active_slave"
wai -v
check_in "$err" "wire: if=bond0 ip=192.168.1.20 port=eth0" \
    "-v, Linux: the route's interface, source address and active bond port"
check_in "$(cat "$IP_LOG")" "-4 route get" "-v, Linux: ip asked for a route"
export IP_NEIGH_OUTPUT='192.168.1.254 dev bond0 lladdr 64:9d:99:b1:4d:67 REACHABLE'
printf 'office gateway 64:9d:99:b1:4d:67\n' >> "$conf"
rm -f -- "$IW_DIR/wlp2s0"
wai -v
check_eq "$out" office "Linux, wire: the gateway's MAC from ip neigh"
check_in "$(cat "$IP_LOG")" "neigh show 192.168.1.254" "Linux, wire: ip neigh asked"
unset IP_OUTPUT IP_NEIGH_OUTPUT
sed '/^office /d' "$conf" > "$conf.new" && mv -- "$conf.new" "$conf"

# Without iw: wpa_cli.  The tool appends /sbin, /usr/sbin and
# /usr/local/bin to PATH, so an iw there cannot be hidden from it.
mkdir -p "$tmp/noiw"
for f in "$fakes"/*; do
    [ "${f##*/}" = iw ] || ln -sf "$f" "$tmp/noiw/"
done
# awk too, from wherever it is found: under the Linux layer, not /usr/bin.
ln -sf "$(command -v awk)" "$tmp/noiw/awk"
sbin=/sbin:/usr/sbin:/usr/local/bin
PATH=$tmp/noiw:/bin:/usr/bin
if PATH=$PATH:$sbin command -v iw > /dev/null; then
    PATH=$fakes:$ORIG_PATH
    pass "Linux, no iw: skipped, this host has iw in /sbin, /usr/sbin or /usr/local/bin"
else
    printf '%s\n' 'bssid=02:00:00:00:00:03' 'ssid=rezo_zero' \
        'wpa_state=COMPLETED' > "$WPA_DIR/wlp2s0"
    wai
    check_eq "$out" home "Linux, no iw: wpa_cli, completed"
    check_eq "$(cat "$WPA_LOG")" "-i wlp2s0 status" "Linux, no iw: wpa_cli asked"
    # wpa_cli escapes a byte outside printable ASCII as \xNN, and a quote,
    # a backslash, ESC, newline, return and tab with a backslash.
    printf '%s\n' 'bssid=02:00:00:00:00:03' 'ssid=Caf\xc3\xa9 Wi Fi' \
        'wpa_state=COMPLETED' > "$WPA_DIR/wlp2s0"
    wai
    check_eq "$out" cafe "Linux, no iw: wpa_cli, an escaped UTF-8 SSID matches"
    printf '%s\n' 'quoted say "hi" a\b' >> "$conf"
    printf '%s\n' 'bssid=02:00:00:00:00:03' 'ssid=say \"hi\" a\\b' \
        'wpa_state=COMPLETED' > "$WPA_DIR/wlp2s0"
    wai
    check_eq "$out" quoted "Linux, no iw: wpa_cli, an escaped quote and backslash match"
    printf 'tab Net\t5G\n' >> "$conf"
    printf '%s\n' 'bssid=02:00:00:00:00:03' 'ssid=Net\t5G' \
        'wpa_state=COMPLETED' > "$WPA_DIR/wlp2s0"
    wai
    check_eq "$out" tab "Linux, no iw: wpa_cli, an escaped tab matches"
    sed '/^quoted /d; /^tab /d' "$conf" > "$conf.new" && mv -- "$conf.new" "$conf"
    printf '%s\n' 'bssid=02:00:00:00:00:03' 'ssid=rezo_zero' \
        'wpa_state=COMPLETED' > "$WPA_DIR/wlp2s0"
    sed 's/COMPLETED/SCANNING/' "$WPA_DIR/wlp2s0" > "$WPA_DIR/x" &&
        mv -- "$WPA_DIR/x" "$WPA_DIR/wlp2s0"
    wai
    check_eq "$out" unknown "Linux, no iw: wpa_cli, scanning: unknown"
    rm -f -- "$tmp/noiw/wpa_cli"
    if PATH=$PATH:$sbin command -v wpa_cli > /dev/null; then
        pass "Linux, neither: skipped, this host has wpa_cli in /sbin, /usr/sbin or /usr/local/bin"
    else
        wai -v
        check_eq "$out" unknown "Linux, neither iw nor wpa_cli: unknown"
        check_in "$err" "neither iw nor wpa_cli to ask wlp2s0" "Linux, neither: -v says so"
    fi
    PATH=$fakes:$ORIG_PATH
fi

export FAKE_UNAME=SunOS
wai
check_rc 1 "an unsupported platform: exit 1"
check_eq "$out" unknown "an unsupported platform: unknown"
check_in "$err" "unsupported platform: SunOS" "an unsupported platform: said so"
export FAKE_UNAME=FreeBSD

for args in 'extra' '-z' '-c' '-i'; do
    # shellcheck disable=SC2086  # each case is a word list
    wai $args
    check_rc 2 "refuses [$args] as a usage error"
done
run where-am-i -h
check_rc 0 "-h: help"

finish
