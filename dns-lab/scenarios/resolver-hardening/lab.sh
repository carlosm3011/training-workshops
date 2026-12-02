# resolver-hardening starts with the group's records in lab. as resolver
# ends: the same as it starts (the default delegation plus the KSK's DS).
# Run with bash on the host (see ../README.md).
set -euo pipefail
exec bash "$(dirname "$0")/../resolver/lab.sh"
