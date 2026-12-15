#!/bin/bash
# What changed between two package locks, as Markdown, PiKVM's packages
# first: those are the gated ones (scripts/build-repo.sh).
#
#   lock-diff.sh <old lock> <new lock> <pikvm list>
#
# <pikvm list>: $WORK/out/repo-pikvm.txt of a build of the new lock.
# Exit status 0 if a PiKVM package changed, 1 if not.
set -euo pipefail
export LC_ALL=C   # sort and join must agree
OLD=$1 NEW=$2 PIKVM=$3
pairs() { awk '$1 == "pkg" { print $2, $3 }' "$1" | sort; }
changes=$(join -a1 -a2 -e - -o 0,1.2,2.2 <(pairs "$OLD") <(pairs "$NEW") | awk '$2 != $3')
pikvm=$(echo "$changes" | awk 'NR == FNR { p[$1] = 1; next } p[$1]' "$PIKVM" - || true)
other=$(echo "$changes" | awk 'NR == FNR { p[$1] = 1; next } $1 != "" && !p[$1]' "$PIKVM" - || true)
table() { echo "| Package | Was | Now |"; echo "| --- | --- | --- |"; echo "$1" | awk 'NF { printf "| %s | %s | %s |\n", $1, $2, $3 }'; }
echo "### PiKVM's packages (gated: they reach devices through our repo)"
echo
if [ -n "$pikvm" ]; then table "$pikvm"; else echo "No change."; fi
echo
echo "### Arch Linux ARM ($(echo "$other" | grep -c . || true) changed; devices take these from Arch Linux ARM directly)"
echo
if [ -n "$other" ]; then echo "<details><summary>List</summary>"; echo; table "$other"; echo; echo "</details>"; else echo "No change."; fi
[ -n "$pikvm" ]
