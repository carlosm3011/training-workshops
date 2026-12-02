# resolver starts with the group's DS in lab., as signing ends: the default
# delegation (ns0-2 with glue) plus the DS of the KSK that setup-group.sh
# made on -0. Run with bash on the host (see ../README.md).
set -euo pipefail
. "$(dirname "$0")/../lib.sh"
lab_default
docker exec "$GROUP-0" sh -c "dnssec-dsfromkey -2 \$(grep -l key-signing /etc/bind/keys/$ZONE/*.key)" \
    | awk '{ print $1, "DS", $4, $5, $6, $7 }'
