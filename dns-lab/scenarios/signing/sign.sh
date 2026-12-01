# Steps 1-5 of chapter 10 (10-Lab-Firma-y-DS.md): sign the zone with KASP on
# groupNN-0, publish the KSK's DS in lab., and check the whole chain. Sourced
# by signing/solve.sh and by hidden-signer/solve.sh, whose chapter 11
# repeats these steps. Leaves $ds and ds_record for the caller.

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
