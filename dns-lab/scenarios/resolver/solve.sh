# The steps of chapter 12 (12-Lab-Resolver.md), as a student does them.
# Keep the two side by side: a change to one is a change to the other.

# q FROM NAME [dig options]: NAME's A through the resolver, from node FROM.
q() { local from=$1 name=$2; shift 2; node "$from" dig +time=3 +tries=2 "$@" "@$NODE3_IPV4" "$name" A; }
st() { grep -oE 'status: [A-Z]+' | cut -d' ' -f2; }
has_ad() { grep -qE '^;; flags:[^;]* ad[ ;]'; }

# 0. The starting point: the group's zone validates through the lab's resolver.
retry 20 eval 'node 0 dig "www.$ZONE" A | has_ad'

# 1. Only for the group: the ACL and the options.
node_sh 3 <<SH
cat > /etc/bind/named.conf.options <<'CONF'
acl grupo {
	10.53.$G.0/24;
	fd53::$G:0/112;
	localhost;
};

options {
	directory "/var/cache/bind";

	recursion yes;
	allow-query { grupo; };
	allow-recursion { grupo; };
	allow-query-cache { grupo; };

	dnssec-validation auto;
	max-recursion-queries 200;

	listen-on-v6 { any; };
};
CONF
named-checkconf
rndc reconfig
SH
retry 20 eval 'q 0 www.lacnic.net | has_ad'
[ "$(master dig +time=3 +tries=1 "@$NODE3_IPV4" www.lacnic.net A | st)" = REFUSED ] || { echo "$GROUP-3 answers outside the group" >&2; exit 1; }

# 2. Validation with the root's anchor: signed names get ad, unsigned don't.
node 3 rndc managed-keys status | grep -q 'name: \.'
q 0 www.google.com | grep -q 'status: NOERROR'

# 3. lab. and the group's own zone: NXDOMAIN (validated) until the
# static-stub, lab.'s anchor, synth-from-dnssec no and a flush.
[ "$(q 0 "www.$ZONE" | st)" = NXDOMAIN ]
node_sh 3 <<'SH'
cat > /etc/bind/named.conf.local <<'CONF'
include "/etc/dnslab/lab-anchor.conf";

zone "lab" {
	type static-stub;
	server-addresses { 10.53.0.1; };
};
CONF
named-checkconf
rndc reconfig
SH
# Still NXDOMAIN: synthesized from the root's NSEC in the cache (RFC 8198).
[ "$(node 3 dig +time=3 @127.0.0.1 "www.$ZONE" A | st)" = NXDOMAIN ]
node_sh 3 <<'SH'
sed -i 's/^\tdnssec-validation auto;/\tdnssec-validation auto;\n\tsynth-from-dnssec no;/' /etc/bind/named.conf.options
named-checkconf
rndc reconfig
rndc flush
SH
retry 20 eval 'q 0 lab SOA | has_ad'
retry 20 eval 'q 0 "www.$ZONE" | has_ad'
retry 10 eval 'node 0 delv-lab "@$NODE3_IPV4" "www.$ZONE" A 2>&1 | grep -q "fully validated"'

# 4. Breaking it on purpose.
# An expired signature: SERVFAIL, the data with +cd; a negative trust
# anchor lets it through, without ad; removed again.
retry 10 eval '[ "$(q 0 www.vencida.lab | st)" = SERVFAIL ]'
[ "$(q 0 www.vencida.lab +cd | st)" = NOERROR ]
node 3 rndc nta vencida.lab >/dev/null
out=$(q 0 www.vencida.lab || true)
[ "$(st <<<"$out")" = NOERROR ] && ! has_ad <<<"$out" || { echo "$GROUP: the NTA didn't let vencida.lab through" >&2; exit 1; }
node 3 rndc nta -remove vencida.lab >/dev/null
[ "$(q 0 www.vencida.lab | st)" = SERVFAIL ]
# A wrong DS for the group's own zone (the Registrador): SERVFAIL once the
# resolver's cache forgets the old one; the right DS back, ad again.
orig=$(lab_records)
wrong=$(awk '$2 == "DS" { d = ""; for (i = 6; i <= NF; i++) d = d $i; c = substr(d, 1, 1); d = (c == "A" ? "B" : "A") substr(d, 2); print $1, "DS", $3, $4, $5, d; next } { print }' <<<"$orig")
lab_set <<<"$wrong"
node 3 rndc flushtree "$ZONE" >/dev/null
retry 20 eval '[ "$(q 0 "www.$ZONE" | st)" = SERVFAIL ]'
lab_set <<<"$orig"
node 3 rndc flushtree "$ZONE" >/dev/null
retry 20 eval 'q 0 "www.$ZONE" | has_ad'

# 5. A client: groupNN-0 uses the group's resolver.
node_sh 0 <<SH
printf 'nameserver $NODE3_IPV4\noptions edns0 trust-ad\n' > /etc/resolv.conf
SH
retry 10 eval 'node 0 dig "www.$ZONE" A | grep -q "^;; SERVER: $NODE3_IPV4#"'
node 0 dig "www.$ZONE" A | has_ad
