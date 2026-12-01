# blank's start and end are the same: named running on the group's nodes
# (the resolver, -3, included) with no zone of its own, and lab. delegating
# the group's zone to ns0-2 with their A and AAAA glue, without a DS. See
# ../README.md.
for n in $NODES; do
    check "$GROUP-$n: named answers rndc" node "$n" rndc status
    check_not "$GROUP-$n: no zone in named.conf.local" node "$n" grep -q '^[[:space:]]*zone' /etc/bind/named.conf.local
done
check "lab. has the default delegation of $ZONE., no DS" test "$(lab_records)" = "$(lab_default)"
