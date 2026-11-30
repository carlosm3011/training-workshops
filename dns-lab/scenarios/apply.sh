#!/usr/bin/env bash
# Put groups at a scenario's starting state (#54): the one piece of code that
# provisions scenarios, run by the just recipes (init, scenario-apply,
# scenario-reset) and later by the web page (#57). Needs bash and the docker
# CLI, nothing else from the host.
#
# Usage: apply.sh [--no-reset] SCENARIO GROUP...
#   GROUP: group01, group02, …
#   --no-reset: skip clearing the nodes (fresh nodes from init)
#
# For each group, in parallel:
#   1. reset its three nodes: stop named, empty /etc/bind, /var/cache/bind and
#      /var/lib/bind, put the image's stock files back (dnslab-seed), keeping
#      the node's rndc key, and start named;
#   2. run the scenario's setup.sh on each node, in order 0, 1, 2;
#   3. replace the group's NS, glue and DS in lab. with the scenario's
#      (lab.sh), or the default delegation, and flush them from the resolver.
# Only the group's containers and its records in lab. are touched.
# Environment: DNSLAB_SCENARIOS (default: this directory), for the tests.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
dir=${DNSLAB_SCENARIOS:-$here}
master=dnslab-master
ttl=60  # lab.'s TTL, as the web page uses
reset=true
if [ "${1:-}" = --no-reset ]; then reset=false; shift; fi
[ $# -ge 2 ] || { echo "usage: apply.sh [--no-reset] SCENARIO GROUP..." >&2; exit 2; }
scenario=$1; shift

"$here/catalog.sh" "$dir" >/dev/null || exit 1
[ -f "$dir/$scenario/scenario.env" ] || { echo "no scenario '$scenario' (see: just scenarios)" >&2; exit 1; }
for grp in "$@"; do
    [[ $grp =~ ^group[0-9][0-9]$ ]] || { echo "not a group name: $grp" >&2; exit 2; }
    for n in 0 1 2; do
        docker container inspect "$grp-$n" >/dev/null 2>&1 || { echo "$grp-$n: no such container" >&2; exit 1; }
    done
done
[ "$(docker inspect -f '{{.State.Running}}' $master 2>/dev/null)" = true ] || { echo "$master is not running" >&2; exit 1; }

# Runs inside a node: back to the image's BIND files, same rndc key.
reset_node='
set -eu
key=$(cat /etc/bind/rndc.key 2>/dev/null || true)
systemctl stop named
find /etc/bind /var/cache/bind /var/lib/bind -mindepth 1 -delete
# dnslab-seed only fills empty directories, so the key goes back after it.
/usr/local/sbin/dnslab-seed >/dev/null
if [ -n "$key" ]; then printf "%s\n" "$key" > /etc/bind/rndc.key; chown root:bind /etc/bind/rndc.key; chmod 640 /etc/bind/rndc.key; fi
systemctl start named
for _ in $(seq 40); do rndc status >/dev/null 2>&1 && exit 0; sleep 0.25; done
echo "named did not come back" >&2; exit 1
'

# The variables setup.sh and lab.sh get (scenarios/README.md).
group_env() {
    local grp=$1 g=$((10#${1#group}))
    echo "GROUP=$grp" "NN=${grp#group}" "G=$g" "ZONE=$grp.lab" "MASTER4=10.53.0.1" "MASTER6=fd53::1"
    for n in 0 1 2; do echo "NODE${n}_IPV4=10.53.$g.$((10 + n))" "NODE${n}_IPV6=fd53::$g:$((10 + n))"; done
}

# Every A/AAAA name below the group's zone in lab. now (glue, current or
# left over), from a transfer of lab. on the master's loopback.
names_below() {
    docker exec $master dig +norec @127.0.0.1 lab. AXFR \
        | awk -v z=".$1." '($4 == "A" || $4 == "AAAA") { n = tolower($1); if (substr(n, length(n) - length(z) + 1) == z) print n }' | sort -u
}

provision() {
    local grp=$1 zone=$1.lab g=$((10#${1#group})) n
    local -a env; read -ra env <<<"$(group_env "$grp" | tr '\n' ' ')"
    if $reset; then
        for n in 0 1 2; do
            if [ "$(docker inspect -f '{{.State.Running}}' "$grp-$n")" != true ]; then
                docker start "$grp-$n" >/dev/null
                for _ in $(seq 60); do
                    case $(docker exec "$grp-$n" systemctl is-system-running 2>/dev/null) in running|degraded) break ;; esac
                    sleep 0.5
                done
            fi
            docker exec "$grp-$n" sh -c "$reset_node" || { echo "$grp-$n: reset failed" >&2; return 1; }
        done
    fi
    for n in 0 1 2; do
        local -a e=(-e "NODE=$n" -e "IPV4=10.53.$g.$((10 + n))" -e "IPV6=fd53::$g:$((10 + n))")
        local v; for v in "${env[@]}"; do e+=(-e "$v"); done
        docker exec -i "${e[@]}" "$grp-$n" bash -s < "$dir/$scenario/setup.sh" \
            || { echo "$grp-$n: $scenario/setup.sh failed" >&2; return 1; }
    done

    local records
    if [ -f "$dir/$scenario/lab.sh" ]; then
        records=$(env "${env[@]}" bash "$dir/$scenario/lab.sh") || { echo "$grp: $scenario/lab.sh failed" >&2; return 1; }
    else
        records=$(for n in 0 1 2; do
            echo "$zone. NS ns$n.$zone."
            echo "ns$n.$zone. A 10.53.$g.$((10 + n))"
            echo "ns$n.$zone. AAAA fd53::$g:$((10 + n))"
        done)
    fi
    # Only NS and DS at the zone, A and AAAA below it: what lab.'s
    # update-policy grants the group, and what the page manages.
    local script="server 127.0.0.1
zone lab.
update delete $zone. IN NS
update delete $zone. IN DS
" owner type rest name
    local below; below=$(names_below "$zone") || { echo "$grp: can't read lab. on $master" >&2; return 1; }
    for name in $below; do
        script+="update delete $name IN A
update delete $name IN AAAA
"
    done
    while read -r owner type rest; do
        [ -n "$owner" ] || continue
        owner=$(tr 'A-Z' 'a-z' <<<"$owner")
        case $type in
            NS|DS) [ "$owner" = "$zone." ] || { echo "$grp: lab.sh: $type must be at $zone.: $owner" >&2; return 1; } ;;
            A|AAAA) [[ $owner == *".$zone." ]] || { echo "$grp: lab.sh: $type must be below $zone.: $owner" >&2; return 1; } ;;
            *) echo "$grp: lab.sh: only NS, DS, A and AAAA: $owner $type $rest" >&2; return 1 ;;
        esac
        script+="update add $owner $ttl IN $type $rest
"
    done <<<"$records"
    script+="send
"
    docker exec -i $master nsupdate -k /etc/bind/dnslab-webapp.key <<<"$script" \
        || { echo "$grp: updating lab. failed" >&2; return 1; }
    docker exec $master rndc flushtree "$zone." resolver >/dev/null 2>&1 || true
    echo "$grp: $scenario"
}

pids=(); failed=()
for grp in "$@"; do provision "$grp" & pids+=("$!:$grp"); done
for p in "${pids[@]}"; do wait "${p%%:*}" || failed+=("${p#*:}"); done
if [ ${#failed[@]} -gt 0 ]; then
    echo "scenario $scenario failed for: ${failed[*]}" >&2
    exit 1
fi
