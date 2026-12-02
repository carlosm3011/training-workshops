# resolver-hardening's start is resolver's end (the same checks), with the
# resolver still telling its version; its end is where chapter 13 leads,
# each setting checked by what it does: no version, hostname or server-id;
# zone transfers refused and logged in seguridad.log; the query log off;
# minimal responses and QNAME minimisation; fetch limits and a cache size;
# serve-stale on, with efimero (TTL 20) on the three servers; example.com
# blocked and www.example.net rewritten by RPZ; a burst of queries limited.
# Read-only, apart from the queries.
case $1 in
start)
    set -- end
    . "$dir/resolver/check.sh"
    check "$GROUP-3 still tells its version (version.bind)" eval '[ -n "$(node 0 dig +short "@$NODE3_IPV4" version.bind CH TXT)" ]'
    ;;
end)
    set -- end
    . "$dir/resolver/check.sh"
    # q NAME TYPE [dig options]: NAME's TYPE through the resolver, from -0
    q() { local name=$1 type=$2; shift 2; node 0 dig +time=3 +tries=2 "$@" "@$NODE3_IPV4" "$name" "$type"; }
    status() { grep -oE 'status: [A-Z]+' | cut -d' ' -f2; }
    config() { node 3 named-checkconf -p | grep -qE "^[[:space:]]*$1"; }
    hidden() { local n; for n in version.bind hostname.bind id.server; do [ -z "$(node 0 dig +short "@$NODE3_IPV4" "$n" CH TXT)" ] || return 1; done; }
    no_transfer() {
        grep -q 'Transfer failed' <<<"$(q localhost AXFR)" \
            && retry 5 node 3 grep -q "zone transfer 'localhost/AXFR/IN' denied" /var/log/named/seguridad.log
    }
    efimero() { [ "$(node "$1" dig +norec @127.0.0.1 "efimero.$ZONE" TXT | awk '$4 == "TXT" { print $2, $5, $6, $7 }')" = '20 "vive 20 segundos"' ]; }
    stale() { local s; s=$(node 3 rndc serve-stale status); grep -q 'stale cache enabled; stale answers enabled' <<<"$s"; }
    burst() {
        local out
        out=$(node_sh 0 <<SH
for i in \$(seq 40); do dig +ignore +tries=1 +time=2 @$NODE3_IPV4 prueba.$ZONE TXT & done 2>&1
wait
SH
)
        grep -q 'timed out' <<<"$out"
    }

    check "$GROUP-3 tells no version, hostname or server-id (CH TXT)" hidden
    check "$GROUP-3 refuses zone transfers (localhost AXFR), logged in /var/log/named/seguridad.log" no_transfer
    check "$GROUP-3 has the query log off" eval 'node 3 rndc status | grep -q "query logging is OFF"'
    check "$GROUP-3: minimal-responses yes" config 'minimal-responses yes;'
    check_not "$GROUP-3: QNAME minimisation not turned off" config 'qname-minimization (off|disabled);'
    check "$GROUP-3: fetches-per-zone, fetches-per-server and max-cache-size set" \
        eval 'config "fetches-per-zone [1-9]" && config "fetches-per-server [1-9]" && config "max-cache-size "'
    check "$GROUP-3 serves stale answers (rndc serve-stale status)" stale
    for n in 0 1 2; do check "$GROUP-$n serves efimero.$ZONE with TTL 20 (step 6)" retry 10 efimero "$n"; done
    check "RPZ: www.example.com is NXDOMAIN through $GROUP-3" eval '[ "$(q www.example.com A | status)" = NXDOMAIN ]'
    check "RPZ: www.example.net is 192.0.2.53 through $GROUP-3" eval '[ "$(q www.example.net A +short)" = 192.0.2.53 ]'
    # Last: the burst uses up prueba.$ZONE's rate for a few seconds.
    check "$GROUP-3 limits a burst of 40 queries for one name (rate-limit)" burst
    ;;
esac
