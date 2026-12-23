#!/bin/bash
# Does PiKVM's repo have other versions than a lock pins? Reads only the
# repo's package list, so it takes seconds, not a build.
#
#   pikvm-updates.sh [lock]      default: rootfs/packages.lock
#
# Lists the changed packages. Exit status 0 if there are any, 1 if not, 2 if
# it could not tell. Packages we build ourselves (packages/) do not count.
set -euo pipefail
export LC_ALL=C   # sort and join must agree
REPO=$(cd "$(dirname "$0")/.." && pwd)
. "$REPO/scripts/versions.env"
LOCK=${1:-$REPO/rootfs/packages.lock}
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
curl -fsSL --retry 3 -o "$tmp/db" "${PIKVM_DB_URL:-$PIKVM_REPO_URL/pikvm.db}" || { echo "cannot read PiKVM's package list" >&2; exit 2; }
# The list is a tar with one directory per package: name-version-release/
tar -tzf "$tmp/db" | sed -n 's|^\([^/]*\)-\([^-/]*-[^-/]*\)/$|\1 \2|p' | sort > "$tmp/pikvm" || exit 2
awk '$1 == "pkg" { print $2, $3 }' "$LOCK" | sort > "$tmp/lock" || exit 2
for d in "$REPO"/packages/*/; do basename "$d"; done | sort > "$tmp/ours"
join "$tmp/lock" "$tmp/pikvm" | join -v1 - "$tmp/ours" > "$tmp/both"
grep -q '^kvmd ' "$tmp/both" || { echo "kvmd is not in both the lock and PiKVM's package list" >&2; exit 2; }
awk '$2 != $3 { print $1 ": " $2 " -> " $3; n++ } END { exit !n }' "$tmp/both"
