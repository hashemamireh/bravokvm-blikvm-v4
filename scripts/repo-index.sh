#!/bin/bash
# Sign and index a staged package repo (build-repo.sh's output):
#   1. sign every package that has no signature yet (ours) with bravoKVM's
#      signing subkey, and check each signature against keys/
#   2. build the database, bravokvm.db, with repo-add, and sign it. (pacman
#      fetches each package's signature from the .sig file next to it.)
#
#   SIGN_KEY=<subkey fingerprint>! [PASSPHRASE_FILE=<file>] repo-index.sh <dir>
#
# The key must be in gpg's keyring ($GNUPGHOME). Needs repo-add, so an Arch
# system: the publish workflow runs this in an archlinux container.
# PUBKEY and KEY_FPR replace keys/ and BRAVOKVM_KEY_FPR, for tests with a
# throwaway key.
set -euo pipefail
DIR=${1:?usage: repo-index.sh <dir>}
: "${SIGN_KEY:?SIGN_KEY: the signing subkey}"
REPO=$(cd "$(dirname "$0")/.." && pwd)
. "$REPO/scripts/versions.env"
PUBKEY=${PUBKEY:-$REPO/keys/bravokvm-packages.asc}
KEY_FPR=${KEY_FPR:-$BRAVOKVM_KEY_FPR}
cd "$DIR"
shopt -s nullglob

sign() {
	gpg --batch --yes --quiet --pinentry-mode loopback ${PASSPHRASE_FILE:+--passphrase-file "$PASSPHRASE_FILE"} \
		--local-user "$SIGN_KEY" --detach-sign --no-armor --output "$1.sig" "$1"
}
# Our public key from keys/, alone in its own keyring: a signature made with
# any other key (a wrong secret in CI) fails here, not on the devices.
CHECK=$(mktemp -d)
trap 'rm -rf "$CHECK"' EXIT
gpg --homedir "$CHECK" --batch --quiet --import "$PUBKEY"
check() {
	gpg --homedir "$CHECK" --batch --status-fd 1 --verify "$1.sig" "$1" 2>/dev/null \
		| awk '$2 == "VALIDSIG" { print $NF }' | grep -qx "$KEY_FPR" \
		|| { echo "$1: not signed by $KEY_FPR"; exit 1; }
}

pkgs=(*.pkg.tar.xz *.pkg.tar.zst)
[ ${#pkgs[@]} -gt 0 ] || { echo "no packages in $DIR"; exit 1; }
for f in "${pkgs[@]}"; do
	[ -f "$f.sig" ] && continue
	sign "$f"; check "$f"
	echo "signed $f"
done

rm -f bravokvm.*
repo-add --quiet bravokvm.db.tar.gz "${pkgs[@]}"
# repo-add makes bravokvm.db and bravokvm.files symlinks; the website needs
# files. pacman fetches bravokvm.db and bravokvm.db.sig.
for x in db files; do
	rm -f "bravokvm.$x"; mv "bravokvm.$x.tar.gz" "bravokvm.$x"
	sign "bravokvm.$x"; check "bravokvm.$x"
done
rm -f bravokvm.*.old
echo "bravokvm.db: ${#pkgs[@]} packages, signed by $KEY_FPR"
