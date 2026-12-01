# hidden-signer starts from blank (blank's checks); its end is where chapter
# 11 leads: the zone signed by groupNN-0, which no longer answers queries and
# is out of the NS set and the delegation; ns1 and ns2 the only public
# servers, serving it signed, with the record added after hiding the signer;
# lab. delegating to ns1/ns2 with glue and one DS, the KSK's; the chain
# validated. Read-only.
case $1 in
start)
    . "$dir/blank/check.sh"
    ;;
end)
    ns_set() { node 1 dig +short +norec @127.0.0.1 "$ZONE" NS | sort | tr '\n' ' '; }
    mname() { node 1 dig +short +norec @127.0.0.1 "$ZONE" SOA | awk '{ print $1 }'; }
    # signed_on N NAME: node N answers NAME's A record signed.
    signed_on() { node "$1" dig +norec +dnssec @127.0.0.1 "$2.$ZONE" A | grep -qE "^$2\.$ZONE\.[[:space:]].*RRSIG[[:space:]]+A[[:space:]]"; }
    refuses() { node "$1" dig +norec "@$NODE0_IPV4" "www.$ZONE" A | grep -q 'status: REFUSED'; }
    # named-checkconf -p prints the block over several lines, the address as a /32; compare without whitespace.
    notify_from_signer() { node "$1" named-checkconf -p | tr -d ' \t\n' | grep -qE "allow-notify\{${NODE0_IPV4//./\\.}(/32)?;\};"; }
    policy() { node 0 rndc dnssec -status "$ZONE" | grep -q 'dnssec-policy: operadores'; }
    lab_delegation() {
        local n a4 a6
        for n in 1 2; do
            a4=NODE${n}_IPV4 a6=NODE${n}_IPV6
            echo "$ZONE. NS ns$n.$ZONE."; echo "ns$n.$ZONE. A ${!a4}"; echo "ns$n.$ZONE. AAAA ${!a6}"
        done | sort
    }
    ksk_ds() {
        node 0 sh -c "dnssec-dsfromkey -2 \$(grep -l key-signing /etc/bind/keys/$ZONE/*.key)" \
            | awk '{ print tolower($1), "DS", $4, $5, $6, toupper($7) }'
    }
    lab_ds() { lab_records | awk '$2 == "DS" { d = ""; for (i = 6; i <= NF; i++) d = d $i; print $1, $2, $3, $4, $5, toupper(d) }'; }
    validated() { node 0 delv-lab @10.53.0.1 "www.$ZONE" A 2>&1 | grep -q 'fully validated'; }

    check "$GROUP-0 signs $ZONE with the operadores policy" policy
    check "the zone's NS set is ns1 and ns2 only" eval '[ "$(ns_set)" = "ns1.$ZONE. ns2.$ZONE. " ]'
    check "the SOA names the signer" eval '[ "$(mname)" = "signer.$ZONE." ]'
    for n in 1 2; do
        check "$GROUP-$n serves www.$ZONE signed" retry 10 signed_on "$n" www
        check "$GROUP-$n has nuevo.$ZONE, signed (added after hiding the signer)" retry 10 signed_on "$n" nuevo
        check "$GROUP-$n accepts NOTIFY only from the signer" notify_from_signer "$n"
        check "the signer refuses queries from $GROUP-$n" refuses "$n"
    done
    check "lab. delegates $ZONE. to ns1 and ns2, with their glue" eval '[ "$(lab_records | grep -v " DS ")" = "$(lab_delegation)" ]'
    check "lab. has exactly one DS for $ZONE., the KSK's" eval 'want=$(ksk_ds); [ -n "$want" ] && [ "$(lab_ds)" = "$want" ]'
    check "delv-lab: www.$ZONE fully validated" retry 20 validated
    ;;
esac
