#!/bin/bash
# Publish a signed package repo (repo-index.sh's output) as the assets of the
# GitHub release "packages", which is BRAVOKVM_REPO_URL. Then delete the
# assets that neither the new database nor the one before it names, so a
# device in the middle of an update still finds its files.
#
#   GH_TOKEN=... repo-publish.sh <dir>
set -euo pipefail
DIR=${1:?usage: repo-publish.sh <dir>}
REPO=$(cd "$(dirname "$0")/.." && pwd)
. "$REPO/scripts/versions.env"
TAG=${BRAVOKVM_REPO_URL##*/}
GH="gh --repo $GITHUB_REPO"
cd "$DIR"
[ -f bravokvm.db ] && [ -f bravokvm.db.sig ] || { echo "$DIR is not indexed (repo-index.sh)"; exit 1; }
# The files a database names.
db_files() { tar -xzOf "$1" --wildcards '*/desc' | awk 'f { print; f = 0 } $0 == "%FILENAME%" { f = 1 }'; }

if ! $GH release view "$TAG" >/dev/null 2>&1; then
	$GH release create "$TAG" --prerelease --title "Package repository" --notes \
"bravoKVM's pacman repository: the assets of this release are the repo. Devices use it as

\`\`\`
[bravokvm]
Server = $BRAVOKVM_REPO_URL
SigLevel = Required
\`\`\`

Packages and database are signed (keys/bravokvm-packages.asc). Published by the publish workflow; do not edit by hand."
fi
prev=$(mktemp -d)
trap 'rm -rf "$prev"' EXIT
$GH release download "$TAG" --pattern bravokvm.db --dir "$prev" 2>/dev/null || true

# Packages first, the database last: a device that sees the new database
# finds its packages. (Between the database and its signature there is a
# moment when pacman reports a bad signature; it passes on the next try.)
pkgs=$(ls | grep -v '^bravokvm\.')
echo "$pkgs" | xargs -n 20 $GH release upload "$TAG" --clobber
$GH release upload "$TAG" --clobber bravokvm.files bravokvm.files.sig
$GH release upload "$TAG" --clobber bravokvm.db bravokvm.db.sig
echo "uploaded $(echo "$pkgs" | grep -vc '\.sig$') packages and the database"

keep=$( { db_files bravokvm.db; [ ! -f "$prev/bravokvm.db" ] || db_files "$prev/bravokvm.db"; } | sort -u)
$GH release view "$TAG" --json assets --jq '.assets[].name' | while read -r a; do
	case $a in bravokvm.db|bravokvm.db.sig|bravokvm.files|bravokvm.files.sig) continue ;; esac
	echo "$keep" | grep -qxF "${a%.sig}" && continue
	$GH release delete-asset "$TAG" "$a" --yes
	echo "deleted $a"
done
echo "published: $BRAVOKVM_REPO_URL"
