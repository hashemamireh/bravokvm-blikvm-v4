#!/bin/bash
# Is there a Linux release newer than the one we build (LINUX_REF)? Releases
# only, never -rc tags. Two kinds:
#   - a newer release of our line: v7.4 while we build v7.4-rc5, or a stable
#     point release, v7.4.3. Taking it is routine (docs/update-runbook.md).
#   - a release of a later line, v7.5: a port, which can wait.
#
#   linux-updates.sh            prints an issue title, then its body
#                               (Markdown); exits 1 if nothing is newer
#
# Tags come from the stable tree, which carries every mainline tag too.
set -euo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd)
. "$REPO/scripts/versions.env"
STABLE=https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git
cur=${LINUX_REF#v}                    # 7.4-rc5
base=${cur%%-rc*}                     # 7.4
line=$(echo "$base" | cut -d. -f1,2)  # 7.4
major=${line%%.*}
re_line="^${line//./\\.}(\\.[0-9]+)?\$"
tags=$(git ls-remote --tags --refs "$STABLE" "v$major.*" "v$((major + 1)).*" \
	| sed 's|.*refs/tags/v||' | grep -E '^[0-9]+\.[0-9]+(\.[0-9]+)?$' | sort -V)
# Newer than what we build? The release of our own -rc counts.
newer() {
	if [ "$1" = "$base" ]; then [ "$cur" != "$base" ]; return; fi
	[ "$(printf '%s\n%s\n' "$base" "$1" | sort -V | tail -1)" = "$1" ]
}
ours=$(echo "$tags" | grep -E "$re_line" | tail -1 || true)
later=$(echo "$tags" | grep -vE "$re_line" | tail -1 || true)
[ -n "$ours" ] && newer "$ours" || ours=
[ -n "$later" ] && newer "$later" || later=
[ -n "$ours$later" ] || { echo "Linux: nothing newer than $LINUX_REF" >&2; exit 1; }

commit() { git ls-remote "$STABLE" "refs/tags/v$1^{}" | cut -f1; }
row() { echo "| \`v$1\` | \`$(commit "$1")\` | $2 |"; }
echo "Linux v${ours:-$later} is out (we build $LINUX_REF)"
echo "We build \`$LINUX_REF\` (\`scripts/versions.env\`). Newer releases:"
echo
echo "| Tag | Commit | What it means |"
echo "| --- | --- | --- |"
[ -z "$ours" ] || row "$ours" "our line ($line): take it, see the runbook's Kernel section"
[ -z "$later" ] || row "$later" "a later line: a port of our patches; can wait"
echo
echo "Taking one: set \`LINUX_REF\` and \`LINUX_COMMIT\` (point releases come from the stable tree: set \`LINUX_REPO\` to $STABLE), then follow \"Kernel\" in \`docs/update-runbook.md\`: build, test slot, smoke test, then the testing branch."
echo
echo "Opened by the nightly workflow. It updates this issue when a newer release appears, and does not reopen a release whose issue was closed."
