#!/bin/bash
# Does the package signing subkey (BRAVOKVM_SIGNING_SUBKEY, in
# keys/bravokvm-packages.asc) expire within DAYS days (default 90)? Once it
# has expired, devices refuse every update signed with it.
#
#   watch-signing-key.sh        prints an issue title, then its body
#                               (Markdown); exits 1 if it is not due
set -euo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd)
. "$REPO/scripts/versions.env"
DAYS=${DAYS:-90}
expires=$(gpg --show-keys --with-colons "$REPO/keys/bravokvm-packages.asc" 2>/dev/null \
	| awk -F: -v k="$BRAVOKVM_SIGNING_SUBKEY" '$1 == "sub" { e = $7 } $1 == "fpr" && $10 == k { print e; exit }')
[ -n "$expires" ] || { echo "subkey $BRAVOKVM_SIGNING_SUBKEY not found in keys/, or it never expires" >&2; exit 2; }
left=$(( (expires - $(date +%s)) / 86400 ))
[ "$left" -lt "$DAYS" ] || { echo "signing subkey: $left days left" >&2; exit 1; }
date=$(date -u -d "@$expires" +%Y-%m-%d 2>/dev/null || date -u -r "$expires" +%Y-%m-%d)

echo "Package signing key expires on $date"
if [ "$left" -lt 0 ]; then
	echo "**The signing subkey \`$BRAVOKVM_SIGNING_SUBKEY\` expired on $date.** Devices refuse every update signed with it."
else
	echo "The signing subkey \`$BRAVOKVM_SIGNING_SUBKEY\` expires on $date, in $left days. After that, devices refuse every update signed with it."
fi
cat <<EOF

1. Extend it with the offline primary key: \`gpg --quick-set-expire $BRAVOKVM_KEY_FPR 2y $BRAVOKVM_SIGNING_SUBKEY\`.
2. Export the public key into \`keys/bravokvm-packages.asc\` and commit it. The secret subkey in the \`packages\` environment needs no change: expiry is part of the public key.
3. Build, test and publish as usual **before $date**: the commit makes a new \`bravokvm-keyring\`, which gives devices the extended key with their next update. A device that has not updated by then refuses updates until its key is replaced by hand (\`docs/securing.md\`).

Opened by the nightly workflow, $DAYS days ahead.
EOF
