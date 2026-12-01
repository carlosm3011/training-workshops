# The steps of chapter 11 (11-Lab-Hidden-Signer.md), as a student does them.
# Keep the two side by side: a change to one is a change to the other.

# Part 1, steps 1-6: chapter 09's steps (the zone, TSIG, NOTIFY).
. "$dir/tsig/solve.sh"
# Part 1, steps 7-11: chapter 10's steps 1-5 (KASP, the DS, the chain).
. "$dir/signing/sign.sh"

# Part 2, 1. The zone file without ns0, the SOA naming the signer, a new serial.
node_sh 0 <<SH
cat > /var/lib/bind/db.$ZONE <<'ZONEFILE'
\$TTL 3600
$ZONE.        IN  SOA   signer.$ZONE. admin.$ZONE. (
                                     2026112801 ; serial
                                     3600       ; refresh
                                     600        ; retry
                                     1209600    ; expire
                                     3600 )     ; minimum
$ZONE.        IN  NS    ns1.$ZONE.
$ZONE.        IN  NS    ns2.$ZONE.
ns1.$ZONE.    IN  A     $NODE1_IPV4
ns1.$ZONE.    IN  AAAA  $NODE1_IPV6
ns2.$ZONE.    IN  A     $NODE2_IPV4
ns2.$ZONE.    IN  AAAA  $NODE2_IPV6
www.$ZONE.    IN  A     $NODE0_IPV4
mail.$ZONE.   IN  A     $NODE0_IPV4
ZONEFILE
named-checkzone $ZONE /var/lib/bind/db.$ZONE
rndc reload $ZONE
SH
ns_set() { node 1 dig +short @127.0.0.1 "$ZONE" NS | sort | tr '\n' ' '; }
retry 30 eval '[ "$(ns_set)" = "ns1.$ZONE. ns2.$ZONE. " ]'

# 2. The public servers accept NOTIFY only from the signer.
for n in 1 2; do
    node_sh "$n" <<SH
sed -i '/allow-transfer { none; };/a\\	allow-notify { $NODE0_IPV4; };' /etc/bind/named.conf.options
named-checkconf && rndc reload
SH
done

# 3. Both public servers serve the zone signed; then ns0 leaves the
# delegation in lab., as the Registrador tab saves it (the DS stays).
for n in 1 2; do
    addr=NODE${n}_IPV4
    retry 15 eval 'node 0 dig "@${!addr}" "www.$ZONE" A +dnssec | grep -q RRSIG'
done
{
    for n in 1 2; do
        a4=NODE${n}_IPV4 a6=NODE${n}_IPV6
        echo "$ZONE. NS ns$n.$ZONE."; echo "ns$n.$ZONE. A ${!a4}"; echo "ns$n.$ZONE. AAAA ${!a6}"
    done
    lab_records | awk '$2 == "DS"'
} | lab_set

# 4. Hide the signer.
node_sh 0 <<'SH'
sed -i '/allow-transfer { none; };/a\	allow-query { none; };' /etc/bind/named.conf.options
named-checkconf && rndc reload
SH

# 5. Check: the public servers answer signed, the signer refuses, the chain
# validates; and the signer is still in charge: a new record reaches them.
retry 15 eval 'node 1 dig "@$NODE0_IPV4" "www.$ZONE" A | grep -q "status: REFUSED"'
retry 30 validated
node_sh 0 <<SH
echo 'nuevo.$ZONE.  IN  A     $NODE0_IPV4' >> /var/lib/bind/db.$ZONE
sed -i 's/2026112801 ; serial/2026112802 ; serial/' /var/lib/bind/db.$ZONE
named-checkzone $ZONE /var/lib/bind/db.$ZONE
rndc reload $ZONE
SH
for n in 1 2; do
    addr=NODE${n}_IPV4
    retry 30 eval 'node 0 dig "@${!addr}" "nuevo.$ZONE" A +dnssec | grep -qE "RRSIG[[:space:]]+A[[:space:]]"'
done
