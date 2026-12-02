#!/bin/sh
# Egress firewall for a network namespace shared with an untrusted container.
#
# The app container joins this container's network namespace
# (network_mode: "service:egress-firewall") and has no capabilities of its own,
# so it cannot change the rules loaded here. They let it reach the public
# internet and nothing else: not the Docker host, not other containers, not the
# LAN, not anything behind a VPN that uses private address space.
#
# Configuration (environment):
#   INGRESS_TCP_PORTS  TCP ports that may be connected to from outside, i.e. the
#                      ports the compose file publishes. Comma or space separated.
#   EGRESS_ALLOW       Private destinations to allow anyway, e.g. a proxy on the
#                      LAN. Entries are IPv4[/prefix][:tcp-port], comma or space
#                      separated: "192.168.1.20:3128, 10.8.0.0/24".
#
# Anything that goes wrong exits non-zero before the keep-alive loop, so the app
# (which waits for this container to be healthy) never starts unfiltered.
set -eu

TABLE=egress_firewall

fail() {
    echo "egress-firewall: $*" >&2
    exit 1
}

split() {
    echo "$1" | tr ',' ' '
}

ingress_rules=""
for port in $(split "${INGRESS_TCP_PORTS:-}"); do
    case "$port" in
        *[!0-9]*) fail "INGRESS_TCP_PORTS: '$port' is not a port number" ;;
    esac
    if [ "$port" -lt 1 ] || [ "$port" -gt 65535 ]; then
        fail "INGRESS_TCP_PORTS: '$port' is out of range"
    fi
    ingress_rules="$ingress_rules
        tcp dport $port accept"
done

allow_rules=""
for entry in $(split "${EGRESS_ALLOW:-}"); do
    # Strict shape check: the entry is pasted into the ruleset below, and nft
    # then rejects anything that is not a real address, prefix or port.
    echo "$entry" | grep -Eq '^[0-9]{1,3}(\.[0-9]{1,3}){3}(/[0-9]{1,2})?(:[0-9]{1,5})?$' \
        || fail "EGRESS_ALLOW: '$entry' is not IPv4[/prefix][:port]"
    address=${entry%%[/:]*}
    for octet in $(echo "$address" | tr '.' ' '); do
        [ "$octet" -le 255 ] || fail "EGRESS_ALLOW: '$address' is not an IPv4 address"
    done
    case "$entry" in
        *:*) allow_rules="$allow_rules
        ip daddr ${entry%%:*} tcp dport ${entry##*:} accept" ;;
        *) allow_rules="$allow_rules
        ip daddr $entry accept" ;;
    esac
done

# Only this table is touched. Docker keeps its own rules in the namespace (the
# redirect that makes its embedded DNS at 127.0.0.11 work) and they must stay.
# Declaring the table before deleting it makes the load atomic and repeatable.
nft -f - <<EOF
table inet $TABLE
delete table inet $TABLE

table inet $TABLE {
    set blocked4 {
        type ipv4_addr
        flags interval
        elements = {
            0.0.0.0/8,
            10.0.0.0/8,
            100.64.0.0/10,
            169.254.0.0/16,
            172.16.0.0/12,
            192.0.0.0/24,
            192.168.0.0/16,
            198.18.0.0/15,
            224.0.0.0/3
        }
    }

    chain output {
        type filter hook output priority filter; policy drop;

        oifname "lo" accept
        ct state established,related accept
$allow_rules
        ip daddr @blocked4 counter reject with icmp type admin-prohibited

        # Public IPv4 only. IPv6 is not enabled on the compose network, so it
        # falls through to the drop policy rather than getting rules of its own.
        meta nfproto ipv4 meta l4proto { tcp, udp } accept

        counter
    }

    chain input {
        type filter hook input priority filter; policy drop;

        iifname "lo" accept
        ct state established,related accept
$ingress_rules

        counter
    }

    chain forward {
        type filter hook forward priority filter; policy drop;
    }
}
EOF

echo "egress-firewall: rules loaded"
nft list table inet "$TABLE"

# Stay alive: the network namespace, and the rules in it, live as long as this
# container does. Sleep in the background so SIGTERM stops it immediately.
trap 'exit 0' TERM INT
while :; do
    sleep 3600 &
    wait $!
done
