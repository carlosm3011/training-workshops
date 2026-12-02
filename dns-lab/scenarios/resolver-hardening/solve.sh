# The steps of chapter 13 (13-Lab-Resolver-Endurecido.md), as a student does
# them. Keep the two side by side: a change to one is a change to the other.

# q FROM NAME TYPE [dig options]: NAME's TYPE through the resolver, from node FROM.
q() { local from=$1 name=$2 type=$3; shift 3; node "$from" dig +time=3 +tries=2 "$@" "@$NODE3_IPV4" "$name" "$type"; }
st() { grep -oE 'status: [A-Z]+' | cut -d' ' -f2; }
has_ad() { grep -qE '^;; flags:[^;]* ad[ ;]'; }
# add_options: the lines on stdin go into the options block of -3's
# named.conf.options, before listen-on-v6, as the chapter says; then
# named-checkconf and rndc reconfig.
add_options() {
    { echo "cat > /tmp/opciones <<'OPC'"; cat; echo "OPC"; cat <<'SH'
awk 'FNR == NR { l = l $0 "\n"; next } /^\tlisten-on-v6/ { printf "%s", l } { print }' /tmp/opciones /etc/bind/named.conf.options > /tmp/options.new
cat /tmp/options.new > /etc/bind/named.conf.options
rm /tmp/opciones /tmp/options.new
named-checkconf
rndc reconfig
SH
    } | node_sh 3
}
# servers start|stop: named on the group's three authoritative nodes.
servers() {
    local n
    for n in 0 1 2; do node "$n" systemctl "$1" named; done
    if [ "$1" = start ]; then for n in 0 1 2; do retry 20 node "$n" rndc status >/dev/null; done; fi
}

# 0. The starting point: chapter 12's resolver, which tells what it is.
retry 20 eval 'q 0 "www.$ZONE" A | has_ad'
[ -n "$(node 0 dig +short "@$NODE3_IPV4" version.bind CH TXT)" ]

# 1. What the resolver says about itself: nothing.
add_options <<'OPC'
	version none;
	hostname none;
	server-id none;

OPC
for name in version.bind hostname.bind id.server; do
    [ -z "$(node 0 dig +short "@$NODE3_IPV4" "$name" CH TXT)" ] || { echo "$GROUP-3 still answers $name" >&2; exit 1; }
done

# 2. A log of what it refuses, and the query log as a tool.
node_sh 3 <<'SH'
mkdir -p /var/log/named
chown bind:bind /var/log/named
cat >> /etc/bind/named.conf.options <<'CONF'

logging {
	channel seguridad {
		file "/var/log/named/seguridad.log" versions 3 size 5m;
		print-time yes;
	};
	channel consultas {
		file "/var/log/named/consultas.log" versions 3 size 20m;
		print-time yes;
	};
	category security { seguridad; default_syslog; };
	category queries { consultas; };
};
CONF
SH
add_options <<'OPC'
	querylog no;

OPC
node 3 rndc status | grep -q 'query logging is OFF'
node 3 rndc querylog on
q 0 "www.$ZONE" A >/dev/null
retry 5 node 3 grep -q "query: www.$ZONE IN A" /var/log/named/consultas.log
node 3 rndc querylog off

# 3. Only a resolver: no zone transfers, minimal responses.
grep -qE '^localhost\.[[:space:]].*SOA' <<<"$(q 0 localhost AXFR)"
add_options <<'OPC'
	allow-transfer { none; };
	minimal-responses yes;

OPC
grep -q 'Transfer failed' <<<"$(q 0 localhost AXFR)"
retry 5 node 3 grep -q "zone transfer 'localhost/AXFR/IN' denied" /var/log/named/seguridad.log

# 4. QNAME minimisation: what the master (lab.'s server) sees, on and off.
captura() {
    node 3 rndc flush
    node 3 sh -c "timeout 6 tcpdump -lni eth0 -c 10 'udp and dst host 10.53.0.1 and dst port 53' 2>/dev/null & sleep 1; dig +short @127.0.0.1 uno.dos.www.$ZONE TXT >/dev/null; wait"
}
out=$(captura)
grep -q "NS? $ZONE\. " <<<"$out" && ! grep -q "uno\.dos" <<<"$out" || { echo "$GROUP-3 doesn't minimise: $out" >&2; exit 1; }
add_options <<'OPC'
	qname-minimization off;

OPC
out=$(captura)
grep -q "TXT? uno\.dos\.www\.$ZONE\. " <<<"$out" || { echo "$GROUP-3: no full name with minimisation off: $out" >&2; exit 1; }
node_sh 3 <<'SH'
sed -i 's/^\tqname-minimization off;/\tqname-minimization relaxed;/' /etc/bind/named.conf.options
named-checkconf
rndc reconfig
SH

# 5. Limits: a rate for answers, fetches, the cache's size.
add_options <<'OPC'
	rate-limit {
		responses-per-second 10;
	};
	fetches-per-zone 200;
	fetches-per-server 400;
	max-cache-size 256m;

OPC
out=$(node_sh 0 <<SH
for i in \$(seq 40); do dig +ignore +tries=1 +time=2 @$NODE3_IPV4 prueba.$ZONE TXT & done 2>&1
wait
SH
)
grep -q 'timed out' <<<"$out" || { echo "$GROUP-3: a burst of 40 queries all answered" >&2; exit 1; }

# 6. serve-stale: a name with a short TTL, the group's servers stopped.
node_sh 0 <<SH
f=/var/lib/bind/db.$ZONE
awk '/; serial/ { sub(/[0-9]+/, \$1 + 1) } { print }' \$f > \$f.new && cat \$f.new > \$f && rm \$f.new
echo 'efimero.$ZONE. 20 IN TXT "vive 20 segundos"' >> \$f
rndc reload $ZONE
SH
for n in 0 1 2; do retry 20 eval "node $n dig +short +norec @127.0.0.1 efimero.$ZONE TXT | grep -q vive"; done
retry 10 eval '[ "$(q 0 "efimero.$ZONE" TXT | st)" = NOERROR ]'
servers stop
sleep 22
[ "$(q 0 "efimero.$ZONE" TXT | st)" = SERVFAIL ] || { echo "$GROUP-3 answered efimero with its servers down, before serve-stale" >&2; exit 1; }
servers start
add_options <<'OPC'
	stale-answer-enable yes;
	stale-cache-enable yes;

OPC
retry 20 eval '[ "$(q 0 "efimero.$ZONE" TXT | st)" = NOERROR ]'
servers stop
sleep 22
out=$(q 0 "efimero.$ZONE" TXT)
servers start
[ "$(st <<<"$out")" = NOERROR ] && grep -q 'EDE: 3 (Stale Answer)' <<<"$out" || { echo "$GROUP-3 served no stale answer: $out" >&2; exit 1; }

# 7. RPZ: block example.com, rewrite www.example.net.
node_sh 3 <<'SH'
cat > /var/lib/bind/db.rpz.local <<'EOF'
$TTL 60
@                   SOA   localhost. root.localhost. 1 3600 600 86400 60
@                   NS    localhost.

; Bloquear un dominio y todo lo que está debajo: NXDOMAIN.
example.com         CNAME .
*.example.com       CNAME .

; Reescribir un nombre: una respuesta local.
www.example.net     A     192.0.2.53
EOF
cat >> /etc/bind/named.conf.local <<'CONF'

zone "rpz.local" {
	type primary;
	file "/var/lib/bind/db.rpz.local";
	allow-query { localhost; };
};
CONF
SH
add_options <<'OPC'
	response-policy { zone "rpz.local"; };

OPC
retry 10 eval '[ "$(q 0 www.example.com A | st)" = NXDOMAIN ]'
[ "$(q 0 www.example.net A +short)" = 192.0.2.53 ]
retry 5 eval 'node 3 journalctl -u named --since "-5min" | grep -q "rpz QNAME NXDOMAIN rewrite www.example.com/A/IN"'
