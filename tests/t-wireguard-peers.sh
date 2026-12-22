#!/bin/sh
# wireguard-peers: the line protocol telegraf reads, byte for byte as the
# telegraf exec helper it replaces printed it; every interface by default;
# tag escaping; a device wg cannot read prints nothing for it and fails;
# the usage.
# shellcheck source=tests/lib.sh
. "$(dirname -- "$0")/lib.sh"

export WG_DIR="$tmp/wg"
mkdir -p "$WG_DIR"

k1='hF2Ub3mVJ0yGq8cP1nW4sXr7tLzA9eD6kB5oI3uY2jQ='
k2='Zq9Wm4Rk7Tn2Pv5Ls8Hx1Cb3Fd6Gj0Ya4Ue7Io2Mw5N='
k3='bM8pQ1vN4cX7zL0kJ3hG6fD9sA2wE5rT8yU1iO4pW7E='

# device DEV TRANSFER HANDSHAKES — wg's two listings for DEV, as files
device() {
    printf '%s\n' "$2" > "$WG_DIR/$1.transfer"
    printf '%s\n' "$3" > "$WG_DIR/$1.latest-handshakes"
}
device vpn-localnet "$k1	1879048192	268435456
$k2	0	0" "$k1 @1766395551
$k2 never"
device vpn-uk "$k3	123456789012	98765432109" "$k3 @1766399999"
printf 'vpn-localnet vpn-uk\n' > "$WG_DIR/interfaces"

today="wireguard_peer,device=vpn-localnet,public_key=hF2Ub3mVJ0yGq8cP1nW4sXr7tLzA9eD6kB5oI3uY2jQ\\= last_handshake_time_ns=1766395551000000000i,rx_bytes=1879048192i,tx_bytes=268435456i
wireguard_peer,device=vpn-localnet,public_key=Zq9Wm4Rk7Tn2Pv5Ls8Hx1Cb3Fd6Gj0Ya4Ue7Io2Mw5N\\= last_handshake_time_ns=0i,rx_bytes=0i,tx_bytes=0i
wireguard_peer,device=vpn-uk,public_key=bM8pQ1vN4cX7zL0kJ3hG6fD9sA2wE5rT8yU1iO4pW7E\\= last_handshake_time_ns=1766399999000000000i,rx_bytes=123456789012i,tx_bytes=98765432109i"
uk=$(printf '%s\n' "$today" | sed -n 3p)

run wireguard-peers vpn-localnet vpn-uk
check_rc 0 "two devices: succeeds"
check_eq "$out" "$today" "the output of today's helper, byte for byte"
check_eq "$err" "" "nothing on stderr"

run wireguard-peers
check_eq "$out" "$today" "no device: every interface wg lists"

device 'a,b c=d' "$k3	1	2" "$k3 never"
run wireguard-peers 'a,b c=d'
check_eq "$out" "wireguard_peer,device=a\\,b\\ c\\=d,public_key=bM8pQ1vN4cX7zL0kJ3hG6fD9sA2wE5rT8yU1iO4pW7E\\= last_handshake_time_ns=0i,rx_bytes=1i,tx_bytes=2i" \
    "a device's comma, space and equals sign are escaped"

: > "$WG_DIR/empty.transfer"
: > "$WG_DIR/empty.latest-handshakes"
run wireguard-peers empty
check_rc 0 "a device without peers: succeeds"
check_eq "$out" "" "a device without peers: no line"

# --- failures: no line for what could not be read --------------------------

export WG_EXIT=1
run wireguard-peers vpn-localnet vpn-uk
check_rc 1 "wg fails: exit 1"
check_eq "$out" "" "wg fails: no line, no zero"
check_in "$err" "cannot read the peers of vpn-localnet" "wg fails: said on stderr"
check_in "$err" "Operation not permitted" "wg fails: wg's own message kept"

run wireguard-peers
check_rc 1 "wg cannot list the interfaces: exit 1"
check_eq "$out" "" "wg cannot list the interfaces: no line"
check_in "$err" "cannot list the WireGuard interfaces" \
    "wg cannot list the interfaces: said on stderr"
unset WG_EXIT

run wireguard-peers vpn-gone vpn-uk
check_rc 1 "a device that is not there: exit 1"
check_eq "$out" "$uk" "a device that is not there: the other's lines only"
check_in "$err" "cannot read the peers of vpn-gone" \
    "a device that is not there: said on stderr"

rm -f -- "$WG_DIR/vpn-localnet.latest-handshakes"
run wireguard-peers vpn-localnet vpn-uk
check_rc 1 "handshakes unreadable: exit 1"
check_eq "$out" "$uk" "handshakes unreadable: no zero handshake printed"

# --- usage ------------------------------------------------------------------

run wireguard-peers -h
check_rc 0 "-h: exit 0"
check_in "$out" "usage: wireguard-peers [device ...]" "-h: the usage"
run wireguard-peers -x
check_rc 2 "an unknown option: exit 2"
check_eq "$out" "" "an unknown option: no line"

finish
