#!/bin/bash
# Did PiKVM change their USB-gadget kernel patches since the ones ours match
# (PIKVM_PATCHES_COMMIT in scripts/versions.env)? A new gadget patch can
# mean a coming kvmd needs a kernel feature we do not have yet.
#
#   watch-pikvm-patches.sh      prints an issue title, then its body
#                               (Markdown); exits 1 if nothing changed
#
# Compares packages/linux-rpi-pikvm/*-pikvm-*.patch in pikvm/packages by
# name without its number (PiKVM renumbers them) and content. Their other
# patches and kernel version bumps are for the Raspberry Pi, and ignored.
# Needs gh (GitHub's API).
set -euo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd)
. "$REPO/scripts/versions.env"
GH_REPO=pikvm/packages
DIR=packages/linux-rpi-pikvm
# "<name without number> <blob sha>" of PiKVM's patches at a commit
patches() {
	gh api "repos/$GH_REPO/contents/$DIR?ref=$1" \
		--jq '.[] | select(.name | test("^[0-9]+-pikvm-.*\\.patch$")) | "\(.name | sub("^[0-9]+-"; "")) \(.sha)"' | sort
}
head=$(gh api "repos/$GH_REPO/commits?path=$DIR&per_page=1" --jq '.[0].sha')
[ "$head" != "$PIKVM_PATCHES_COMMIT" ] || { echo "PiKVM's kernel patches: no commit since ours" >&2; exit 1; }
old=$(patches "$PIKVM_PATCHES_COMMIT")
new=$(patches "$head")
changes=$(join -a1 -a2 -e - -o 0,1.2,2.2 <(echo "$old") <(echo "$new") | awk '$2 != $3 {
	print ($2 == "-" ? "added" : $3 == "-" ? "removed" : "changed"), $1 }')
[ -n "$changes" ] || { echo "PiKVM's kernel patches: commits since ours, but no gadget patch changed" >&2; exit 1; }

echo "PiKVM changed their kernel patches (${head:0:12})"
echo "PiKVM's USB-gadget kernel patches ([\`$DIR\`](https://github.com/$GH_REPO/tree/$head/$DIR)) changed since the commit ours match, \`${PIKVM_PATCHES_COMMIT:0:12}\`:"
echo
echo "| Change | Patch |"
echo "| --- | --- |"
echo "$changes" | while read -r what name; do echo "| $what | \`$name\` |"; done
echo
echo "All changes: https://github.com/$GH_REPO/compare/$PIKVM_PATCHES_COMMIT...$head"
echo
echo "Port what matters to the BliKVM v4 into \`patches/linux/\` (see its README for what we leave out and why), or decide it does not apply. Then set \`PIKVM_PATCHES_COMMIT\` in \`scripts/versions.env\` to \`$head\` and close this issue. Check this before taking a kvmd that may depend on it."
echo
echo "Opened by the nightly workflow. It updates this issue when PiKVM changes the patches again."
