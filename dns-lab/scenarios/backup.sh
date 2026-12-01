#!/usr/bin/env bash
# Back up a lab environment: every node's config, zones and keys, the
# master's state, the credentials and the active scenario, to STATE/backups.
# The one backup code, run as root: by `just backup` (with sudo), and by the
# web page before a scenario switch or a group reset (#57, #58), in its
# container. It lives here because the web image gets this directory.
#
# Usage: backup.sh STATE     prints "saved FILE (…)"
#        backup.sh --items   prints what of STATE makes up an environment
set -euo pipefail

# What of state/ makes up an environment (backed up, restored, torn down); not
# backups/, nor branding/ (the login page's logos and texts, #50, kept across
# environments).
items="env scenario credentials nodes master shared web caddy"
if [ "${1:-}" = --items ]; then echo "$items"; exit 0; fi
[ $# -eq 1 ] || { echo "usage: backup.sh STATE | --items" >&2; exit 2; }
state=$1
[ -r "$state/env" ] || { echo "No environment to back up: $state/env is created by 'just init'." >&2; exit 1; }
host=$(sed -n 's/^DNSLAB_HOST=//p' "$state/env")
# backups/ and the files in it belong to whoever owns state/ (the instructor's
# user, not root), so `just restore` can read them without sudo.
if [ ! -d "$state/backups" ]; then mkdir "$state/backups"; chown --reference="$state" "$state/backups"; fi
# One backup at a time (the page and a terminal may start one together).
exec 9<"$state/backups"
flock 9
# One second resolution: wait out a backup taken in the same second
# (destroy right after a manual backup) rather than overwrite it.
while file="$state/backups/dns-lab-$host-$(date +%Y%m%d-%H%M%S).tar.gz"; [ -e "$file" ]; do sleep 1; done
present=$(cd "$state" && ls -d $items 2>/dev/null || true)
# Numeric owners, so a restore gives zones and keys back to the containers'
# bind uid whatever the host calls it. GNU tar exits 1 if a running named
# wrote a file while it was read.
rc=0; (umask 077; tar -czf - --numeric-owner --warning=no-file-changed -C "$state" $present > "$file") || rc=$?
(( rc <= 1 )) || { rm -f "$file"; echo "backup failed (tar exit $rc)" >&2; exit 1; }
chmod 600 "$file"
chown --reference="$state/backups" "$file"
echo "saved $file ($(du -h "$file" | cut -f1); $(ls "$state/nodes" | wc -l) nodes, master, credentials)"
