# Sidecar that owns the app container's network namespace and filters what
# leaves it. See egress-firewall.sh for the rules and docker-compose.yml for how
# it is wired in.
FROM alpine:3.24@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf

RUN apk add --no-cache nftables

COPY egress-firewall.sh /usr/local/bin/egress-firewall
COPY host-addresses.sh /usr/local/bin/host-addresses
RUN chmod 0755 /usr/local/bin/egress-firewall /usr/local/bin/host-addresses

ENTRYPOINT ["/usr/local/bin/egress-firewall"]
