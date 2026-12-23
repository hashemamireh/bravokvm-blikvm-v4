#!/bin/bash
# Check the published package repo the way a device sees it
# (BRAVOKVM_REPO_URL): the database's signature against keys/, and every
# package it names: present, with the size and sha256 the database gives.
# Catches a missing site or a changed file before devices do.
#
#   watch-repo.sh               prints an issue title, then its body
#                               (Markdown); exits 1 if all is well or
#                               nothing has been released yet
set -euo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd)
. "$REPO/scripts/versions.env"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
get() { curl -sSL --retry 3 -o "$2" -w '%{http_code}' "$BRAVOKVM_REPO_URL/$1" || true; }

code=$(get bravokvm.db "$T/db")
if [ "$code" = 404 ]; then
	tags=$(git ls-remote --tags "https://github.com/$GITHUB_REPO" 'v*')
	[ -n "$tags" ] || { echo "repo: nothing released yet" >&2; exit 1; }
fi
problems=()
if [ "$code" != 200 ]; then
	problems+=("\`bravokvm.db\`: HTTP $code")
else
	if [ "$(get bravokvm.db.sig "$T/db.sig")" != 200 ]; then
		problems+=("\`bravokvm.db.sig\`: missing")
	else
		mkdir -m700 "$T/g"
		gpg --homedir "$T/g" --batch --quiet --import "$REPO/keys/bravokvm-packages.asc" 2>/dev/null
		gpg --homedir "$T/g" --batch --status-fd 1 --verify "$T/db.sig" "$T/db" 2>/dev/null \
			| awk '$2 == "VALIDSIG" { print $NF }' | grep -qx "$BRAVOKVM_KEY_FPR" \
			|| problems+=("\`bravokvm.db\`: not signed by $BRAVOKVM_KEY_FPR")
	fi
	# One line per package: file, size, sha256, as the database records them.
	mkdir "$T/x"; tar -xzf "$T/db" -C "$T/x"
	n=0
	for desc in "$T"/x/*/desc; do
		read -r file size sha < <(awk '/^%(FILENAME|CSIZE|SHA256SUM)%$/ { k = $0; next }
			k { v[k] = $0; k = "" } END { print v["%FILENAME%"], v["%CSIZE%"], v["%SHA256SUM%"] }' "$desc")
		n=$((n + 1))
		c=$(get "$file" "$T/pkg")
		if [ "$c" != 200 ]; then problems+=("\`$file\`: HTTP $c"); continue; fi
		[ "$(wc -c < "$T/pkg" | tr -d ' ')" = "$size" ] || { problems+=("\`$file\`: size differs from the database"); continue; }
		[ "$(sha256sum "$T/pkg" | cut -d' ' -f1)" = "$sha" ] || problems+=("\`$file\`: sha256 differs from the database")
	done
	[ "$n" -gt 0 ] || problems+=("\`bravokvm.db\` names no packages")
fi
[ ${#problems[@]} -gt 0 ] || { echo "repo: database signed, $n packages present and matching" >&2; exit 1; }

echo "Package repo check failed"
echo "The published package repo ($BRAVOKVM_REPO_URL) is not what devices should see:"
echo
printf -- '- %s\n' "${problems[@]}"
echo
echo "Devices refuse a database or package that does not verify, so updates stop until this is fixed. To repair it, run the publish workflow again with the same build run and a new version number. If a file changed and no publish explains it, treat it as a security incident (\`SECURITY.md\`)."
echo
echo "Opened by the nightly workflow. It does not close this issue by itself."
