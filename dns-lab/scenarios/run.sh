#!/usr/bin/env bash
# Run a scenario's solve.sh or check.sh for one group (#55): the one runner
# for the just recipes (scenario-solve, scenario-check), test-scenarios, and
# later the web page.
#
# Usage: run.sh solve|check-start|check-end SCENARIO GROUP
#
# The script is sourced in a subshell with `set -euo pipefail`, after lib.sh
# and group_vars GROUP, so it has the group's variables (GROUP, ZONE, G, …)
# and lib.sh's functions (node, node_sh, master, check, retry, lab_records,
# lab_default, lab_set). check.sh gets start or end as $1.
# Environment: DNSLAB_SCENARIOS (default: this directory), for the tests.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
dir=${DNSLAB_SCENARIOS:-$here}
[ $# -eq 3 ] || { echo "usage: run.sh solve|check-start|check-end SCENARIO GROUP" >&2; exit 2; }
step=$1 scenario=$2 grp=$3
case $step in
    solve) script=solve.sh; args=() ;;
    check-start) script=check.sh; args=(start) ;;
    check-end) script=check.sh; args=(end) ;;
    *) echo "unknown step: $step (solve, check-start or check-end)" >&2; exit 2 ;;
esac
[ -f "$dir/$scenario/scenario.env" ] || { echo "no scenario '$scenario' (see: just scenarios)" >&2; exit 1; }
[ -f "$dir/$scenario/$script" ] || { echo "scenario $scenario has no $script" >&2; exit 1; }
[[ $grp =~ ^group[0-9][0-9]$ ]] || { echo "not a group name: $grp" >&2; exit 2; }
. "$here/lib.sh"
for n in $NODES; do
    [ "$(docker inspect -f '{{.State.Running}}' "$grp-$n" 2>/dev/null)" = true ] || { echo "$grp-$n is not running" >&2; exit 1; }
done

group_vars "$grp"
set -- "${args[@]+"${args[@]}"}"
. "$dir/$scenario/$script"
