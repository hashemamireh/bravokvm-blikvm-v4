#!/bin/bash
# Did a source of our kernel patches change the files we take from it, since
# the commit we last reviewed (pinned in scripts/versions.env)?
#
#   watch-patches.sh pikvm | reddragon | woffko
#
#   pikvm      pikvm/packages, packages/linux-rpi-pikvm/*-pikvm-*.patch: the
#              USB-gadget patches, our patches/linux/1xxx-pikvm-*. A new one
#              can mean a coming kvmd needs a kernel feature we lack.
#   reddragon  USA-RedDragon/blikvm, kernel/*.patch: the video engine driver
#              and more, our patches/linux/01xx-reddragon-*.
#   woffko     woffko/Hardened-BliKVM, the encoder in
#              kernel/hardened-blikvm-ve/ that RedDragon's 0015 imported (our
#              0115); it reaches us through RedDragon, but RedDragon may not
#              follow it.
#
# Prints an issue title, then its body (Markdown); exits 1 if nothing
# changed. Files are compared by content (git's blob id); patch files by
# name without their number, since the sources renumber them. Everything
# else in those repos (their apps, dependency bumps, docs) is ignored.
# Needs gh (GitHub's API).
set -euo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd)
. "$REPO/scripts/versions.env"
case ${1:-} in
pikvm)
	NAME="PiKVM's kernel patches" GH_REPO=pikvm/packages DIR=packages/linux-rpi-pikvm
	PIN=$PIKVM_PATCHES_COMMIT VAR=PIKVM_PATCHES_COMMIT
	MATCH='^[0-9]+-pikvm-.*\.patch$' OURS='[0-9]*-' ;;
reddragon)
	NAME="RedDragon's kernel patches" GH_REPO=USA-RedDragon/blikvm DIR=kernel
	PIN=$REDDRAGON_PATCHES_COMMIT VAR=REDDRAGON_PATCHES_COMMIT
	MATCH='^[0-9]+-.*\.patch$' OURS='[0-9]*-reddragon- [0-9]*-hilliard-' ;;   # their 0007-0010: our hilliard-*, from the same series
woffko)
	NAME="Hardened BliKVM's encoder" GH_REPO=woffko/Hardened-BliKVM DIR=kernel/hardened-blikvm-ve
	PIN=$WOFFKO_ENCODER_COMMIT VAR=WOFFKO_ENCODER_COMMIT
	MATCH='^ve_(enc|enc_abi|enc_plan|hw)\.[ch]$' OURS= ;;
*) echo "usage: watch-patches.sh pikvm|reddragon|woffko" >&2; exit 2 ;;
esac
# "<name without its number> <blob id>" of the files we take,
# at a commit. An empty list means the source moved or renamed them: that
# fails the watch rather than passing as "no change".
files() {
	local json out
	json=$(gh api "repos/$GH_REPO/contents/$DIR?ref=$1")
	out=$(jq -r --arg m "$MATCH" '.[] | select(.type == "file") | select(.name | test($m))
		| "\(.name | sub("^[0-9]+-"; "")) \(.sha)"' <<< "$json" | sort)
	[ -n "$out" ] || { echo "$NAME: no files matching $MATCH in $GH_REPO $DIR at $1" >&2; return 3; }
	echo "$out"
}
# Do we carry it? Patches: one of ours with the same name; the encoder: all
# of it, in 0115.
carried() {
	if [ -z "$OURS" ]; then echo "yes (0115)"; return; fi
	# shellcheck disable=SC2086 # the glob must expand
	local p f=
	for p in $OURS; do   # our name prefixes for this source
		f=$(cd "$REPO/patches/linux" && ls $p"$1" 2>/dev/null | head -1) || true
		[ -z "$f" ] || break
	done
	if [ -n "$f" ]; then echo "yes (${f%%-*})"; else echo no; fi
}
head=$(gh api "repos/$GH_REPO/commits?path=$DIR&per_page=1" --jq '.[0].sha')
[ "$head" != "$PIN" ] || { echo "$NAME: no commit since ours" >&2; exit 1; }
old=$(files "$PIN") || exit 3
new=$(files "$head") || exit 3
changes=$(join -a1 -a2 -e - -o 0,1.2,2.2 <(echo "$old") <(echo "$new") | awk '$2 != $3 {
	print ($2 == "-" ? "added" : $3 == "-" ? "removed" : "changed"), $1 }')
[ -n "$changes" ] || { echo "$NAME: commits since ours, none to the files we take" >&2; exit 1; }

# No parentheses: report-issue.sh files each commit as its own news.
echo "$NAME changed at ${head:0:12}"
echo "[\`$GH_REPO\`](https://github.com/$GH_REPO/tree/$head/$DIR) changed files we take since \`${PIN:0:12}\`, the commit ours match (\`$VAR\` in \`scripts/versions.env\`):"
echo
echo "| Change | File | We carry it |"
echo "| --- | --- | --- |"
echo "$changes" | while read -r what name; do echo "| $what | \`$name\` | $(carried "$name") |"; done
echo
echo "All changes: https://github.com/$GH_REPO/compare/$PIN...$head"
echo
echo "Port what matters to the BliKVM v4 into \`patches/linux/\` (its README says what we leave out and why), or decide it does not apply. Then set \`$VAR\` to \`$head\` and close this issue."
echo
echo "Opened by the nightly workflow. It updates this issue when the files change again."
