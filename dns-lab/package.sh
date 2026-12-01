#!/usr/bin/env bash
# Package a lab release, so the lab runs without cloning the repository:
# OUT/dns-lab-<VERSION>.tar.gz, one directory dns-lab-<VERSION>/ with
#   dns-lab/                    this directory at REF, plus COMMIT
#   dns-dnssec-for-operators/   the book's chapters (*.md), which the web
#                               image renders as the guides and the scenario
#                               catalog checks, at the same relative path.
# The release workflow runs it for a dns-lab/v* tag and attaches the file;
# run it by hand to try a package. Needs a git checkout.
#
# Usage: package.sh OUT [REF]   (REF defaults to HEAD)
set -euo pipefail
[ $# -ge 1 ] || { echo "usage: package.sh OUT [REF]" >&2; exit 2; }
out=$(mkdir -p "$1" && cd "$1" && pwd)
ref=${2:-HEAD}
cd "$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
version=$(git show "$ref:dns-lab/VERSION")
commit=$(git rev-parse --short "$ref^{commit}")
name="dns-lab-$version"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
git archive --format=tar --prefix="$name/" "$ref" dns-lab \
    $(git ls-tree --name-only "$ref" dns-dnssec-for-operators/ | grep '\.md$') | tar -x -C "$tmp"
# The justfile reads the commit from here when there's no git (status, state/version).
echo "$commit" > "$tmp/$name/dns-lab/COMMIT"
# No extended attributes or AppleDouble files when packed on a Mac.
COPYFILE_DISABLE=1 tar --no-xattrs -czf "$out/$name.tar.gz" -C "$tmp" "$name"
echo "$out/$name.tar.gz ($version, $commit; $(du -h "$out/$name.tar.gz" | cut -f1))"
