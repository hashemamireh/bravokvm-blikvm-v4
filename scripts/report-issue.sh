#!/bin/bash
# Open or update a GitHub issue from a watch script's report (its first line
# the title, the rest the body), so each watch keeps at most one open issue.
#
#   report-issue.sh <report> <prefix> [--again]
#
# <prefix>: how this watch's titles start ("Linux v"): an open issue whose
# title starts with it is updated instead of opening another.
# Without --again, a report that was already filed (an issue of any state
# with this title, or the same title up to " (") is not filed again: closing
# its issue means "seen". With --again (problems that can come back, such as
# a broken repo), only an open issue counts. Needs gh and GH_TOKEN.
set -euo pipefail
REPORT=$1 PREFIX=$2 AGAIN=${3:-}
title=$(head -1 "$REPORT")
body=$(mktemp)
trap 'rm -f "$body"' EXIT
tail -n +2 "$REPORT" > "$body"
key=${title%% (*}
state=all; [ "$AGAIN" != --again ] || state=open
seen=$(gh issue list --state "$state" --limit 200 --search "\"$key\" in:title" --json title \
	| jq --arg t "$title" --arg k "$key (" '[.[] | select(.title == $t or (.title | startswith($k)))] | length')
if [ "$seen" -gt 0 ] && [ "$AGAIN" != --again ]; then
	echo "already filed: $title"
	exit 0
fi
open=$(gh issue list --state open --limit 200 --search "\"$PREFIX\" in:title" --json number,title \
	| jq -r --arg p "$PREFIX" '[.[] | select(.title | startswith($p))][0].number // empty')
if [ -n "$open" ]; then
	gh issue edit "$open" --title "$title" --body-file "$body"
	echo "updated #$open: $title"
else
	gh issue create --title "$title" --body-file "$body"
fi
