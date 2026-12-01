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

# 1-5. Sign the zone, publish the DS, check the chain.
. "$dir/signing/sign.sh"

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
