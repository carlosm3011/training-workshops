# signing's start is tsig's end (the same checks), with the zone not yet
# signed; its end is where chapter 10 leads: the zone signed with the
# "operadores" policy and served signed by the three nodes, the test record
# of step 0 on all three, exactly one DS in lab., matching the KSK, and the
# chain validated. Read-only.
case $1 in
start)
    set -- end
    . "$dir/tsig/check.sh"
    check_not "$GROUP-0 doesn't sign $ZONE yet (no DNSKEY)" eval 'node 0 dig +short +norec @127.0.0.1 "$ZONE" DNSKEY | grep -q .'
    ;;
end)
    signed() { node "$1" dig +norec +dnssec @127.0.0.1 "www.$ZONE" A | grep -qE "^www\.$ZONE\.[[:space:]].*RRSIG[[:space:]]+A[[:space:]]"; }
    prueba() { [ "$(node "$1" dig +short +norec @127.0.0.1 "prueba.$ZONE" TXT)" = '"punto de partida"' ]; }
    policy() { node 0 rndc dnssec -status "$ZONE" | grep -q 'dnssec-policy: operadores'; }
    two_keys() { [ "$(node 0 sh -c "ls /etc/bind/keys/$ZONE/*.key | wc -l")" = 2 ]; }
    # The KSK's DS (digest type 2), as lab_records prints it.
    ksk_ds() {
        node 0 sh -c "dnssec-dsfromkey -2 \$(grep -l key-signing /etc/bind/keys/$ZONE/*.key)" \
            | awk '{ print tolower($1), "DS", $4, $5, $6, toupper($7) }'
    }
    lab_ds() { lab_records | awk '$2 == "DS" { d = ""; for (i = 6; i <= NF; i++) d = d $i; print $1, $2, $3, $4, $5, toupper(d) }'; }
    one_matching_ds() { local want have; want=$(ksk_ds); have=$(lab_ds); [ -n "$want" ] && [ "$have" = "$want" ]; }
    validated() { node 0 delv-lab @10.53.0.1 "www.$ZONE" A 2>&1 | grep -q 'fully validated'; }
    ad() { node 0 dig "www.$ZONE" A | grep -qE '^;; flags:[^;]* ad[ ;]'; }

    check "$GROUP-0 signs $ZONE with the operadores policy" policy
    check "$GROUP-0: two keys in /etc/bind/keys/$ZONE" two_keys
    for n in 0 1 2; do
        check "$GROUP-$n serves www.$ZONE signed (RRSIG)" retry 20 signed "$n"
        check "$GROUP-$n has prueba.$ZONE (step 0)" prueba "$n"
    done
    check "lab. has exactly one DS for $ZONE., the KSK's" one_matching_ds
    check "lab. keeps the default delegation of $ZONE." eval '[ "$(lab_records | grep -v " DS ")" = "$(lab_default)" ]'
    check "delv-lab: www.$ZONE fully validated" retry 20 validated
    check "the lab resolver sets ad for www.$ZONE" retry 10 ad
    ;;
esac
