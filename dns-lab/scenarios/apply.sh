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
#   1. reset its nodes (lib.sh's NODES: 0-2 and the resolver, 3): stop
#      named, empty /etc/bind, /var/cache/bind and /var/lib/bind, put the
#      image's stock files back (dnslab-seed), keeping the node's rndc key,
#      restore its route and /etc/resolv.conf (dnslab-net), remove
#      /var/log/named, and start named;
#   2. run the scenario's setup.sh on each node, in order 0, 1, 2, 3, then its
#      setup-group.sh (if any) on the host, sourced like solve.sh (run.sh);
#   3. replace the group's NS, glue and DS in lab. with the scenario's
#      (lab.sh), or the default delegation, and flush them from the resolver.
# Only the group's containers and its records in lab. are touched.
# Environment: DNSLAB_SCENARIOS (default: this directory), for the tests.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
dir=${DNSLAB_SCENARIOS:-$here}
. "$here/lib.sh"
reset=true
if [ "${1:-}" = --no-reset ]; then reset=false; shift; fi
[ $# -ge 2 ] || { echo "usage: apply.sh [--no-reset] SCENARIO GROUP..." >&2; exit 2; }
scenario=$1; shift

"$here/catalog.sh" "$dir" >/dev/null || exit 1
[ -f "$dir/$scenario/scenario.env" ] || { echo "no scenario '$scenario' (see: just scenarios)" >&2; exit 1; }
for grp in "$@"; do
    [[ $grp =~ ^group[0-9][0-9]$ ]] || { echo "not a group name: $grp" >&2; exit 2; }
    for n in $NODES; do
        docker container inspect "$grp-$n" >/dev/null 2>&1 || { echo "$grp-$n: no such container" >&2; exit 1; }
    done
done
[ "$(docker inspect -f '{{.State.Running}}' $MASTER 2>/dev/null)" = true ] || { echo "$MASTER is not running" >&2; exit 1; }

# Runs inside a node: back to the image's BIND files, same rndc key.
reset_node='
set -eu
key=$(cat /etc/bind/rndc.key 2>/dev/null || true)
systemctl stop named
find /etc/bind /var/cache/bind /var/lib/bind -mindepth 1 -delete
# dnslab-seed only fills empty directories, so the key goes back after it.
/usr/local/sbin/dnslab-seed >/dev/null
if [ -n "$key" ]; then printf "%s\n" "$key" > /etc/bind/rndc.key; chown root:bind /etc/bind/rndc.key; chmod 640 /etc/bind/rndc.key; fi
# The route and /etc/resolv.conf back to the master (a scenario may point a
# node at the resolver of its group, #80). No apostrophes: this is quoted.
/usr/local/sbin/dnslab-net >/dev/null
# Logs a scenario asked named to write (#81).
rm -rf /var/log/named
systemctl start named
for _ in $(seq 40); do rndc status >/dev/null 2>&1 && exit 0; sleep 0.25; done
echo "named did not come back" >&2; exit 1
'

provision() {
    local grp=$1 g=$((10#${1#group})) n
    local -a env; read -ra env <<<"$(group_env "$grp" | tr '\n' ' ')"
    if $reset; then
        for n in $NODES; do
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
    for n in $NODES; do
        local -a e=(-e "NODE=$n" -e "IPV4=10.53.$g.$((10 + n))" -e "IPV6=fd53::$g:$((10 + n))")
        local v; for v in "${env[@]}"; do e+=(-e "$v"); done
        docker exec -i "${e[@]}" "$grp-$n" bash -s < "$dir/$scenario/setup.sh" \
            || { echo "$grp-$n: $scenario/setup.sh failed" >&2; return 1; }
    done

    group_vars "$grp"
    if [ -f "$dir/$scenario/setup-group.sh" ]; then
        ( set -euo pipefail; set --; . "$dir/$scenario/setup-group.sh" ) >/dev/null \
            || { echo "$grp: $scenario/setup-group.sh failed" >&2; return 1; }
    fi
    local records
    if [ -f "$dir/$scenario/lab.sh" ]; then
        records=$(bash "$dir/$scenario/lab.sh") || { echo "$grp: $scenario/lab.sh failed" >&2; return 1; }
    else
        records=$(lab_default)
    fi
    lab_set <<<"$records" || return 1
    echo "$grp: $scenario"
}

pids=(); failed=()
for grp in "$@"; do provision "$grp" & pids+=("$!:$grp"); done
for p in "${pids[@]}"; do wait "${p%%:*}" || failed+=("${p#*:}"); done
if [ ${#failed[@]} -gt 0 ]; then
    echo "scenario $scenario failed for: ${failed[*]}" >&2
    exit 1
fi
