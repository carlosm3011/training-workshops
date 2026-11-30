# The steps of chapter 09 (09-Lab-Transferencias-TSIG.md), as a student does
# them. Keep the two side by side: a change to one is a change to the other.

# 1. Security options, on the three nodes.
for n in 0 1 2; do
    node_sh "$n" <<'SH'
cat > /etc/bind/named.conf.options <<'CONF'
options {
	directory "/var/cache/bind";
	dnssec-validation auto;
	listen-on-v6 { any; };

	recursion no;
	allow-recursion { none; };
	allow-transfer { none; };
};
CONF
named-checkconf && rndc reload
SH
done

# 2. The primary zone on groupNN-0.
node_sh 0 <<SH
cat > /var/lib/bind/db.$ZONE <<'ZONEFILE'
\$TTL 3600
$ZONE.        IN  SOA   ns0.$ZONE. admin.$ZONE. (
                                     2026112701 ; serial
                                     3600       ; refresh
                                     600        ; retry
                                     1209600    ; expire
                                     3600 )     ; minimum
$ZONE.        IN  NS    ns0.$ZONE.
$ZONE.        IN  NS    ns1.$ZONE.
$ZONE.        IN  NS    ns2.$ZONE.
ns0.$ZONE.    IN  A     $NODE0_IPV4
ns0.$ZONE.    IN  AAAA  $NODE0_IPV6
ns1.$ZONE.    IN  A     $NODE1_IPV4
ns1.$ZONE.    IN  AAAA  $NODE1_IPV6
ns2.$ZONE.    IN  A     $NODE2_IPV4
ns2.$ZONE.    IN  AAAA  $NODE2_IPV6
www.$ZONE.    IN  A     $NODE0_IPV4
ZONEFILE
chown bind:bind /var/lib/bind/db.$ZONE
named-checkzone $ZONE /var/lib/bind/db.$ZONE
SH

# 3. The TSIG key: generated on groupNN-0, its file copied to -1 and -2 by
# pasting what `cat` shows, and included at the top of named.conf.local on
# the three nodes.
node_sh 0 <<'SH'
tsig-keygen transfer-key > /etc/bind/transfer-key.key
chown root:bind /etc/bind/transfer-key.key
chmod 640 /etc/bind/transfer-key.key
SH
key=$(node 0 cat /etc/bind/transfer-key.key)
for n in 1 2; do
    node_sh "$n" <<SH
cat > /etc/bind/transfer-key.key <<'EOF'
$key
EOF
chown root:bind /etc/bind/transfer-key.key
chmod 640 /etc/bind/transfer-key.key
SH
done
for n in 0 1 2; do
    node_sh "$n" <<'SH'
sed -i '1i include "/etc/bind/transfer-key.key";' /etc/bind/named.conf.local
SH
done

# 4. The zone on the primary.
node_sh 0 <<SH
cat >> /etc/bind/named.conf.local <<'CONF'

zone "$ZONE" {
    type primary;
    file "/var/lib/bind/db.$ZONE";
    allow-transfer { key transfer-key; };
    also-notify { $NODE1_IPV4; $NODE2_IPV4; };
    notify yes;
};
CONF
named-checkconf
rndc reload
SH
retry 10 test -n "$(node 0 dig @127.0.0.1 "$ZONE" SOA +short)"

# 5. The secondaries.
for n in 1 2; do
    node_sh "$n" <<SH
cat >> /etc/bind/named.conf.local <<'CONF'

zone "$ZONE" {
    type secondary;
    primaries { $NODE0_IPV4 key transfer-key; };
    file "/var/cache/bind/$ZONE.secondary";
};
CONF
named-checkconf && rndc reload
SH
done
serial() { node "$1" dig @127.0.0.1 "$ZONE" SOA +short | awk '{print $3}'; }
for n in 1 2; do retry 15 eval "[ \"\$(serial $n)\" = 2026112701 ]"; done

# 6. NOTIFY: a new record and serial on the primary, reloading the zone only.
node_sh 0 <<SH
echo 'mail.$ZONE.   IN  A     $NODE0_IPV4' >> /var/lib/bind/db.$ZONE
sed -i 's/2026112701 ; serial/2026112702 ; serial/' /var/lib/bind/db.$ZONE
named-checkzone $ZONE /var/lib/bind/db.$ZONE
rndc reload $ZONE
SH
for n in 1 2; do retry 15 eval "[ \"\$(node $n dig @127.0.0.1 mail.$ZONE A +short)\" = $NODE0_IPV4 ]"; done
