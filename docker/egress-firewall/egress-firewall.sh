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
#   INGRESS_TCP_PORTS    TCP ports that may be connected to from outside, i.e.
#                        the ports the compose file publishes. Comma or space
#                        separated.
#   EGRESS_ALLOW         Destinations to allow despite the blocks below, e.g. a
#                        proxy on the LAN. Entries are IPv4[/prefix][:tcp-port],
#                        comma or space separated: "192.168.1.20:3128, 10.8.0.0/24".
#   HOST_ADDRESSES_FILE  File listing the Docker host's own IPv4 addresses, one
#                        per line (written by host-addresses.sh). They are
#                        blocked too: a server's public address is in no private
#                        range, yet services listening on it are local to the host.
#
# Anything that goes wrong exits non-zero before the keep-alive loop, so the app
# (which waits for this container to be healthy) never starts unfiltered.
set -eu

TABLE=egress_firewall
REJECT="counter reject with icmp type admin-prohibited"

fail() {
    echo "egress-firewall: $*" >&2
    exit 1
}

split() {
    echo "$1" | tr ',' ' '
}

is_ipv4() {
    echo "$1" | grep -Eq '^[0-9]{1,3}(\.[0-9]{1,3}){3}$' || return 1
    for octet in $(echo "$1" | tr '.' ' '); do
        [ "$octet" -le 255 ] || return 1
    done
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
    # then rejects anything that is not a real prefix or port.
    echo "$entry" | grep -Eq '^[0-9.]+(/[0-9]{1,2})?(:[0-9]{1,5})?$' && is_ipv4 "${entry%%[/:]*}" \
        || fail "EGRESS_ALLOW: '$entry' is not IPv4[/prefix][:port]"
    case "$entry" in
        *:*) allow_rules="$allow_rules
        ip daddr ${entry%%:*} tcp dport ${entry##*:} accept" ;;
        *) allow_rules="$allow_rules
        ip daddr $entry accept" ;;
    esac
done

# Networks this namespace is directly attached to: the Docker bridge, with the
# host's gateway address and any sibling containers on it. Normally inside a
# private range already, but Docker's address pools are configurable.
local_rules=""
for cidr in $(ip -4 -o addr show | awk '$2 != "lo" { print $4 }'); do
    is_ipv4 "${cidr%%/*}" || fail "unexpected interface address '$cidr'"
    local_rules="$local_rules
        ip daddr $cidr $REJECT"
done

host_rules=""
if [ -n "${HOST_ADDRESSES_FILE:-}" ]; then
    [ -s "$HOST_ADDRESSES_FILE" ] || fail "$HOST_ADDRESSES_FILE is missing or empty"
    while read -r address; do
        is_ipv4 "$address" || fail "$HOST_ADDRESSES_FILE: '$address' is not an IPv4 address"
        case "$address" in
            127.*) continue ;;
        esac
        host_rules="$host_rules
        ip daddr $address $REJECT"
    done < "$HOST_ADDRESSES_FILE"
fi

# Only this table is touched. Docker keeps its own rules in the namespace (the
# redirect that makes its embedded DNS at 127.0.0.11 work) and they must stay.
# Declaring the table before deleting it makes the load atomic and repeatable.
if ! nft -f - <<EOF
table inet $TABLE
delete table inet $TABLE

table inet $TABLE {
    # Private, link-local (cloud metadata), carrier-grade NAT, benchmarking,
    # multicast and reserved space, plus Azure's platform address.
    set blocked4 {
        type ipv4_addr
        flags interval
        elements = {
            0.0.0.0/8,
            10.0.0.0/8,
            100.64.0.0/10,
            168.63.129.16,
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
$local_rules
$host_rules
        ip daddr @blocked4 $REJECT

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
then
    fail "could not load the rules. If nft reported 'No such file or directory' or" \
        "'Operation not supported', the Docker host's kernel lacks a netfilter module." \
        "On the host, run: sudo modprobe nf_tables nft_ct nft_reject_inet" \
        "(list them in /etc/modules-load.d/ to keep them across reboots), then start again."
fi

# Self-test: loaded rules are not proof the kernel enforces them. Send one
# connection attempt to 192.0.0.8 (the IPv4 dummy address of RFC 7600, inside
# the blocked set) and require that the blocking rule counted it.
if [ -n "$(ip -4 route show default)" ]; then
    if nc -z -w 2 192.0.0.8 9 2>/dev/null; then
        fail "self-test failed: a connection to a blocked address went through"
    fi
    nft list chain inet "$TABLE" output | grep '@blocked4' | grep -Eq 'packets [1-9]' \
        || fail "self-test failed: the blocking rule did not see a blocked connection attempt"
    echo "egress-firewall: self-test passed, a connection to a blocked address was rejected"
else
    echo "egress-firewall: no default route, self-test skipped"
fi

echo "egress-firewall: rules loaded"
nft list table inet "$TABLE"

# Stay alive: the network namespace, and the rules in it, live as long as this
# container does. Sleep in the background so SIGTERM stops it immediately.
trap 'exit 0' TERM INT
while :; do
    sleep 3600 &
    wait $!
done
