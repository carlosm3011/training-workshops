# tsig's start is blank's; its end is where chapter 09 leads (its "Al
# terminar" list and summary table). Read-only.
case $1 in
start)
    . "$dir/blank/check.sh"
    ;;
end)
    serial() { node "$1" dig +short +norec @127.0.0.1 "$ZONE" SOA | awk '{print $3}'; }
    # serves N: node N answers the zone authoritatively (aa), at the final serial.
    serves() { node "$1" dig +norec @127.0.0.1 "$ZONE" SOA | grep -qE '^;; flags:[^;]* aa[ ;]' && [ "$(serial "$1")" = 2026112702 ]; }
    mail() { [ "$(node "$1" dig +short +norec @127.0.0.1 "mail.$ZONE" A)" = "$NODE0_IPV4" ]; }
    refuses_recursion() { node 0 dig +rec "@$1" www.lacnic.net A | grep -q 'status: REFUSED'; }
    key_file() { [ "$(node "$1" stat -c '%U:%G %a' /etc/bind/transfer-key.key)" = "root:bind 640" ]; }
    secret() { node "$1" awk -F'"' '/secret/ { print $2 }' /etc/bind/transfer-key.key; }
    same_secret() { local s; s=$(secret 0); [ -n "$s" ] && [ "$(secret 1)" = "$s" ] && [ "$(secret 2)" = "$s" ]; }
    # axfr FROM_NODE SERVER [key]: does SERVER transfer the zone to FROM_NODE?
    axfr() { node "$1" dig ${3:+-k /etc/bind/transfer-key.key} "@$2" "$ZONE" AXFR | grep -qE "^$ZONE\.[[:space:]].*SOA"; }
    resolves() { [ "$(node 0 dig +short "@$MASTER4" "www.$ZONE" A)" = "$NODE0_IPV4" ]; }

    for n in 0 1 2; do
        check "$GROUP-$n serves $ZONE (aa) at serial 2026112702" retry 10 serves "$n"
        check "$GROUP-$n has mail.$ZONE" retry 10 mail "$n"
    done
    for n in 0 1 2; do
        addr=NODE${n}_IPV4
        check "$GROUP-$n refuses recursion" refuses_recursion "${!addr}"
        check "$GROUP-$n: /etc/bind/transfer-key.key, root:bind 640" key_file "$n"
    done
    check "the three nodes share one TSIG secret" same_secret
    check_not "the primary refuses AXFR without the key" axfr 1 "$NODE0_IPV4"
    check "the primary transfers with the key" axfr 1 "$NODE0_IPV4" key
    check_not "a secondary refuses AXFR without the key (allow-transfer none)" axfr 0 "$NODE1_IPV4"
    check "the lab resolver answers www.$ZONE through lab." retry 10 resolves
    check "lab. keeps the default delegation of $ZONE., no DS" test "$(lab_records)" = "$(lab_default)"
    ;;
esac
