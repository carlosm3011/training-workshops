# The steps of chapter 10 (10-Lab-Firma-y-DS.md), as a student does them.
# Keep the two side by side: a change to one is a change to the other.

# 0. Check the starting point: the key files, the serial on the three
# nodes, a change on the primary that reaches the secondaries, AXFR closed.
for n in 0 1 2; do
    node "$n" ls -l /etc/bind/transfer-key.key >/dev/null
    node "$n" grep -n transfer-key /etc/bind/named.conf.local >/dev/null
done
node_sh 0 <<SH
echo 'prueba.$ZONE. IN  TXT   "punto de partida"' >> /var/lib/bind/db.$ZONE
sed -i 's/2026112702 ; serial/2026112703 ; serial/' /var/lib/bind/db.$ZONE
named-checkzone $ZONE /var/lib/bind/db.$ZONE
rndc reload $ZONE
SH
for n in 1 2; do retry 15 eval "[ \"\$(node $n dig @127.0.0.1 prueba.$ZONE TXT +short)\" = '\"punto de partida\"' ]"; done
if node 0 dig "@$NODE0_IPV4" "$ZONE" AXFR | grep -q SOA; then echo "$GROUP: AXFR without the key worked" >&2; exit 1; fi

# 1. Key directory and policy, on groupNN-0.
node_sh 0 <<SH
mkdir -p /etc/bind/keys/$ZONE
chown bind:bind /etc/bind/keys/$ZONE
cat >> /etc/bind/named.conf.options <<'CONF'

dnssec-policy "operadores" {
    keys {
        ksk lifetime unlimited algorithm ecdsap256sha256;
        zsk lifetime P90D algorithm ecdsap256sha256;
    };

    dnskey-ttl PT1H;
    publish-safety PT1H;
    retire-safety PT1H;
    signatures-refresh P5D;
    signatures-validity P2W;
    signatures-validity-dnskey P2W;
    max-zone-ttl P1D;
    purge-keys P90D;
};
CONF
SH

# 2. Inline signing: three lines in the zone's stanza, then rndc reconfig.
node_sh 0 <<SH
sed -i '\\|file "/var/lib/bind/db.$ZONE";|a\\    key-directory "/etc/bind/keys/$ZONE";\\n    dnssec-policy "operadores";\\n    inline-signing yes;\\n' /etc/bind/named.conf.local
named-checkconf
rndc reconfig
SH
retry 30 eval 'node 0 rndc dnssec -status "$ZONE" | grep -q "dnssec-policy: operadores"'

# 3. Check the signature: the DNSKEY on the primary and a secondary; after
# signing completes, rndc sync and dnssec-verify.
retry 30 eval 'node 0 dig @127.0.0.1 "$ZONE" DNSKEY +dnssec | grep -q RRSIG'
retry 30 eval 'node 1 dig @127.0.0.1 "www.$ZONE" A +dnssec | grep -q RRSIG'
retry 90 eval 'node 0 rndc sync "$ZONE" >/dev/null && node 0 dnssec-verify -I raw -o "$ZONE" "/var/lib/bind/db.$ZONE.signed" >/dev/null 2>&1'

# 4. The DS, from the KSK, published in lab. as the Registrador tab does.
ksk=$(node 0 sh -c "grep -l key-signing /etc/bind/keys/$ZONE/*.key")
ds=$(node 0 dnssec-dsfromkey "$ksk")  # owner IN DS tag algorithm type digest
ds_record() { awk '{ print $1, "DS", $4, $5, $6, $7 }' <<<"$ds"; }
{ lab_default; ds_record; } | lab_set

# 5. The whole chain.
validated() { node 0 delv-lab @10.53.0.1 "www.$ZONE" A 2>&1 | grep -q 'fully validated'; }
retry 30 validated

# Breaking it on purpose (chapter 10, "Romperla a propósito"):
# 1. no DS: the answer still comes, without validation;
lab_default | lab_set
retry 30 eval 'node 0 delv-lab @10.53.0.1 "$ZONE" SOA 2>&1 | grep -q "unsigned answer"'
# 2. a wrong DS (one digest character changed): SERVFAIL, data still there with +cd;
wrong=$(awk '{ d = $7; c = substr(d, 1, 1); d = (c == "A" ? "B" : "A") substr(d, 2); print $1, "DS", $4, $5, $6, d }' <<<"$ds")
{ lab_default; echo "$wrong"; } | lab_set
retry 30 eval 'node 0 dig "www.$ZONE" A | grep -q "status: SERVFAIL"'
node 0 dig +cd "www.$ZONE" A | grep -q 'status: NOERROR'
# 3. fixed: the right DS again.
{ lab_default; ds_record; } | lab_set
retry 30 validated
