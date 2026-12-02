#!/bin/sh
# Lists the Docker host's own IPv4 addresses, one per line, into
# $HOST_ADDRESSES_FILE for egress-firewall.sh to block.
#
# This is the only container in the stack that runs in the host's network
# namespace (network_mode: host), because that is the only place the host's
# addresses can be seen. It has no capabilities, opens no connections and
# exits as soon as the file is written.
set -eu
set -o pipefail

out="${HOST_ADDRESSES_FILE:?HOST_ADDRESSES_FILE is not set}"

ip -4 -o addr show | awk '{ print $4 }' | cut -d/ -f1 | sort -u > "$out.tmp"
[ -s "$out.tmp" ] || { echo "host-addresses: found no IPv4 addresses" >&2; exit 1; }
mv "$out.tmp" "$out"

echo "host-addresses: $(wc -l < "$out") address(es) recorded"
