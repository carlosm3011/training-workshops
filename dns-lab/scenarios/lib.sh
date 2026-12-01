# Shared by the scenario scripts that run on the host (#55): apply.sh, and
# run.sh, which sources it before a scenario's solve.sh or check.sh, so those
# can use the functions below directly. Sourced, not run. Needs the docker CLI.

MASTER=dnslab-master
LAB_TTL=60  # lab.'s TTL, as the web page uses

# A group's nodes (#79): 0-2 serve its zone (ns0-2 in lab.), 3 is its
# recursive resolver. Node N is groupNN-N at 10.53.G.(10+N), fd53::G:(10+N).
NODES="0 1 2 3"

# The variables a scenario's scripts get for a group (scenarios/README.md),
# exported: GROUP NN G ZONE MASTER4 MASTER6 NODE0_IPV4 … NODE3_IPV6.
group_vars() {
    export GROUP=$1 NN=${1#group} G=$((10#${1#group})) ZONE=$1.lab MASTER4=10.53.0.1 MASTER6=fd53::1
    local n
    for n in $NODES; do export "NODE${n}_IPV4=10.53.$G.$((10 + n))" "NODE${n}_IPV6=fd53::$G:$((10 + n))"; done
}

# The same, as KEY=value lines, for `docker exec -e`.
group_env() {
    ( group_vars "$1"; for v in GROUP NN G ZONE MASTER4 MASTER6; do echo "$v=${!v}"; done
      for n in $NODES; do echo "NODE${n}_IPV4=10.53.$G.$((10 + n))"; echo "NODE${n}_IPV6=fd53::$G:$((10 + n))"; done )
}

# node N CMD…: run CMD in the group's node N (stdin passed through).
node() { local n=$1; shift; docker exec -i "$GROUP-$n" "$@"; }
# node_sh N: run the shell script on stdin in node N, as a student would type it.
node_sh() { docker exec -i "$GROUP-$1" bash -s; }
# master CMD…: run CMD in the master.
master() { docker exec -i "$MASTER" "$@"; }

# retry SECONDS CMD…: run CMD every half second until it succeeds, at most
# SECONDS; returns its last status.
retry() {
    local end=$(( $(date +%s) + $1 )); shift
    until "$@"; do (( $(date +%s) < end )) || return 1; sleep 0.5; done
}

# check DESCRIPTION CMD…: run CMD quietly; print "ok   DESCRIPTION" or
# "FAIL DESCRIPTION" (to stderr) and return CMD's status. `check_not` expects
# CMD to fail. With `set -e`, a check.sh stops at its first failing check.
check() { local what=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok   $GROUP: $what"; else echo "FAIL $GROUP: $what" >&2; return 1; fi; }
check_not() { local what=$1; shift; if "$@" >/dev/null 2>&1; then echo "FAIL $GROUP: $what" >&2; return 1; else echo "ok   $GROUP: $what"; fi; }

# The default delegation of the group's zone in lab., as lab_records prints
# it: to the three authoritative nodes, not the resolver.
lab_default() {
    local n
    for n in 0 1 2; do
        echo "$ZONE. NS ns$n.$ZONE."
        echo "ns$n.$ZONE. A 10.53.$G.$((10 + n))"
        echo "ns$n.$ZONE. AAAA fd53::$G:$((10 + n))"
    done | sort
}

# The group's records in lab. now, sorted, one "owner TYPE rdata" per line:
# NS and DS at its zone, A and AAAA below it. From a transfer of lab. on the
# master's loopback.
lab_records() {
    master dig +norec @127.0.0.1 lab. AXFR | awk -v z="$ZONE." '
        { o = tolower($1); below = substr(o, length(o) - length(z)) == "." z }
        (o == z && ($4 == "NS" || $4 == "DS")) || (below && ($4 == "A" || $4 == "AAAA")) {
            r = o " " $4; for (i = 5; i <= NF; i++) r = r " " ($4 == "NS" ? tolower($i) : $i); print r
        }' | sort
}

# lab_set: replace the group's records in lab. with those on stdin (lab.sh's
# form: "owner TYPE rdata", NS and DS at the zone, A and AAAA below it), in
# one nsupdate with the web page's key, then flush the zone from the resolver.
lab_set() {
    local records owner type rest name below
    records=$(cat)
    # Only what lab.'s update-policy grants the group, and the page manages.
    local script="server 127.0.0.1
zone lab.
update delete $ZONE. IN NS
update delete $ZONE. IN DS
"
    below=$(lab_records | awk '$2 == "A" || $2 == "AAAA" { print $1 }' | sort -u) || { echo "$GROUP: can't read lab. on $MASTER" >&2; return 1; }
    for name in $below; do
        script+="update delete $name IN A
update delete $name IN AAAA
"
    done
    while read -r owner type rest; do
        [ -n "$owner" ] || continue
        owner=$(tr 'A-Z' 'a-z' <<<"$owner")
        case $type in
            NS|DS) [ "$owner" = "$ZONE." ] || { echo "$GROUP: lab.: $type must be at $ZONE.: $owner" >&2; return 1; } ;;
            A|AAAA) [[ $owner == *".$ZONE." ]] || { echo "$GROUP: lab.: $type must be below $ZONE.: $owner" >&2; return 1; } ;;
            *) echo "$GROUP: lab.: only NS, DS, A and AAAA: $owner $type $rest" >&2; return 1 ;;
        esac
        script+="update add $owner $LAB_TTL IN $type $rest
"
    done <<<"$records"
    script+="send
"
    master nsupdate -k /etc/bind/dnslab-webapp.key <<<"$script" || { echo "$GROUP: updating lab. failed" >&2; return 1; }
    master rndc flushtree "$ZONE." resolver >/dev/null 2>&1 || true
}
