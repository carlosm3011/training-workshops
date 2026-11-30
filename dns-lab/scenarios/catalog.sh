#!/usr/bin/env bash
# The scenario catalog (#53): checks every scenario under SCENARIOS_DIR and
# prints one tab-separated line per scenario, sorted by ORDER then name:
#
#   name  order  title  description  chapter
#
# Usage: catalog.sh [SCENARIOS_DIR [BOOK_DIR]]
# Defaults: this script's directory and ../../dns-dnssec-for-operators.
#
# scenario.env is parsed, never sourced: only lines KEY="value" (or comments
# and blank lines), so the web app can read it the same way. All problems
# are reported, to stderr, before exiting 1; nothing is printed then.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
dir=${1:-$here}
book=${2:-$here/../../dns-dnssec-for-operators}
keys="TITLE DESCRIPTION CHAPTER ORDER"
errors=()
rows=()

err() { errors+=("$1: $2"); }

shopt -s nullglob
for d in "$dir"/*/; do
    name=$(basename "$d")
    if [[ ! $name =~ ^[a-z][a-z0-9-]*$ ]]; then
        err "$name" "invalid scenario name (lowercase letters, digits and '-', starting with a letter)"
        continue
    fi
    env="$d/scenario.env"
    if [ ! -f "$env" ]; then err "$name" "no scenario.env"; continue; fi
    for k in $keys; do unset "v_$k"; done
    n=0
    while IFS= read -r line || [ -n "$line" ]; do
        n=$((n + 1))
        [[ $line =~ ^[[:space:]]*(#.*)?$ ]] && continue
        if [[ $line =~ ^([A-Z_]+)=\"([^\"]*)\"$ ]]; then
            k=${BASH_REMATCH[1]}
            if [[ " $keys " != *" $k "* ]]; then err "$name" "scenario.env line $n: unknown key $k"
            elif eval "[ -n \"\${v_$k+set}\" ]"; then err "$name" "scenario.env line $n: $k set twice"
            else printf -v "v_$k" '%s' "${BASH_REMATCH[2]}"; fi
        else
            err "$name" "scenario.env line $n: not KEY=\"value\": $line"
        fi
    done < "$env"
    # v_TITLE, v_DESCRIPTION, v_CHAPTER, v_ORDER (bash 3 has no associative arrays).
    for k in $keys; do
        val=$(eval "printf '%s' \"\${v_$k:-}\"")
        [ -n "$val" ] || err "$name" "scenario.env: $k missing or empty"
        [[ $val != *$'\t'* ]] || err "$name" "$k contains a tab"
    done
    if [ -n "${v_ORDER:-}" ] && [[ ! $v_ORDER =~ ^[0-9]+$ ]]; then err "$name" "ORDER is not a number: $v_ORDER"; fi
    if [ -n "${v_CHAPTER:-}" ]; then
        if [[ ! $v_CHAPTER =~ ^[0-9][0-9]-[A-Za-z0-9-]+\.md$ ]]; then err "$name" "CHAPTER is not a book chapter file name: $v_CHAPTER"
        elif [ ! -f "$book/$v_CHAPTER" ]; then err "$name" "CHAPTER $v_CHAPTER not found in $book"; fi
    fi
    if [ ! -f "$d/setup.sh" ]; then err "$name" "no setup.sh"; fi
    for f in "$d"/*.sh; do
        bash -n "$f" 2>/dev/null || err "$name" "$(basename "$f"): bash syntax error"
    done
    rows+=("$(printf '%s\t%s\t%s\t%s\t%s' "$name" "${v_ORDER:-}" "${v_TITLE:-}" "${v_DESCRIPTION:-}" "${v_CHAPTER:-}")")
done

[ -d "$dir/blank" ] || err "blank" "the default scenario is missing"

if [ ${#errors[@]} -gt 0 ]; then
    printf 'scenario catalog %s:\n' "$dir" >&2
    printf '  %s\n' "${errors[@]}" >&2
    exit 1
fi
printf '%s\n' "${rows[@]}" | sort -t$'\t' -k2,2n -k1,1
