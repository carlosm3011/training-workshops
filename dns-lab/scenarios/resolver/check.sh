# resolver's start is signing's end (the same checks) with the resolver,
# -3, still as Ubuntu installs BIND; its end is where chapter 12 leads: -3
# a validating resolver for the group only, that finds lab. through a
# static-stub with lab.'s anchor, validates the group's own zone and public
# names, answers SERVFAIL for vencida.lab. with no negative trust anchor
# left, and groupNN-0 using it. Read-only.
case $1 in
start)
    set -- end
    . "$dir/signing/check.sh"
    check "$GROUP-3: named answers rndc" node 3 rndc status
    check_not "$GROUP-3: no zone in named.conf.local" node 3 grep -q '^[[:space:]]*zone' /etc/bind/named.conf.local
    check_not "$GROUP-3: no allow-recursion yet (Ubuntu's options)" node 3 grep -q allow-recursion /etc/bind/named.conf.options
    ;;
end)
    set -- end
    . "$dir/signing/check.sh"
    # q FROM NAME [dig options]: NAME's A through the resolver, asked from node FROM
    q() { local from=$1 name=$2; shift 2; node "$from" dig +time=3 +tries=2 "$@" "@$NODE3_IPV4" "$name" A; }
    status() { grep -oE 'status: [A-Z]+' | cut -d' ' -f2; }
    ad() { grep -qE '^;; flags:[^;]* ad[ ;]'; }
    validated() { q "$1" "$2" | ad; }
    outside() { [ "$(master dig +time=3 +tries=1 "@$NODE3_IPV4" www.lacnic.net A | status)" = REFUSED ]; }
    servfail() { [ "$(q 0 www.vencida.lab | status)" = SERVFAIL ] && [ "$(q 0 www.vencida.lab +cd | status)" = NOERROR ]; }
    no_nta() { ! node 3 rndc nta -dump | grep -qiE 'vencida|group'; }
    client() {
        node 0 grep -qx "nameserver $NODE3_IPV4" /etc/resolv.conf \
            && node 0 dig "www.$ZONE" A | grep -q "^;; SERVER: $NODE3_IPV4#" && node 0 dig "www.$ZONE" A | ad
    }

    check "$GROUP-3 refuses recursion from outside the group (the master)" outside
    check "$GROUP-3 resolves www.lacnic.net for $GROUP-1, validated (ad)" retry 20 validated 1 www.lacnic.net
    check "$GROUP-3 validates lab. (ad), with lab.'s anchor" retry 10 eval 'node 1 dig +time=3 "@$NODE3_IPV4" lab. SOA | ad'
    check "$GROUP-3 validates www.$ZONE (ad), the group's own signed zone" retry 10 validated 1 "www.$ZONE"
    check "$GROUP-3 answers over IPv6 too" eval '[ "$(node 1 dig +time=3 "@$NODE3_IPV6" "www.$ZONE" A | status)" = NOERROR ]'
    check "www.vencida.lab: SERVFAIL (expired signatures), NOERROR with +cd" retry 10 servfail
    check "$GROUP-3 has no negative trust anchor left" no_nta
    check "$GROUP-0 uses $GROUP-3 as its resolver (/etc/resolv.conf), with ad for www.$ZONE" retry 10 client
    ;;
esac
