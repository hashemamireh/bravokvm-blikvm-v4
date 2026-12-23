#!/bin/bash
# The website devices update from: BRAVOKVM_REPO_URL, on GitHub Pages. Put a
# signed package repo (repo-index.sh's output) into the site's directory,
# with the packages the site serves now next to it, so a device in the middle
# of an update still finds its files. Each publish replaces the whole site,
# so it never holds more than these two sets.
#
#   repo-site.sh <signed repo> <site>
#
# The publish workflow uploads <site>. (GitHub caches files for up to 10
# minutes: right after a publish, pacman may see the new database with the
# old signature and report a bad signature. It passes on a later try.)
set -euo pipefail
DIR=${1:?usage: repo-site.sh <signed repo> <site>}
SITE=${2:?usage: repo-site.sh <signed repo> <site>}
REPO=$(cd "$(dirname "$0")/.." && pwd)
. "$REPO/scripts/versions.env"
URL=${REPO_URL:-$BRAVOKVM_REPO_URL}   # REPO_URL: for tests
[ -f "$DIR/bravokvm.db" ] && [ -f "$DIR/bravokvm.db.sig" ] || { echo "$DIR is not indexed (repo-index.sh)"; exit 1; }
DEST=$SITE/${BRAVOKVM_REPO_URL##*/}
rm -rf "$SITE"; mkdir -p "$DEST"
cp "$DIR"/* "$DEST/"
echo "new: $(ls "$DEST" | grep -c '\.pkg\.tar\.[a-z]*$') packages"

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
get() { curl -sSL --retry 5 --retry-all-errors -o "$2" -w '%{http_code}' "$URL/$1"; }
code=$(get bravokvm.db "$T/db") || true
case $code in
	200) ;;
	404) echo "nothing published yet: no packages to keep"; rm -f "$T/db" ;;
	*) echo "$URL/bravokvm.db: HTTP $code. Not publishing: the packages devices may be fetching now would be lost."; exit 1 ;;
esac
if [ -f "$T/db" ]; then
	n=0
	mkdir "$T/x"; tar -xzf "$T/db" -C "$T/x"
	for desc in "$T"/x/*/desc; do
		read -r file sha < <(awk '/^%(FILENAME|SHA256SUM)%$/ { k = $0; next }
			k { v[k] = $0; k = "" } END { print v["%FILENAME%"], v["%SHA256SUM%"] }' "$desc")
		case $file in ''|*/*) echo "bad file name in the published database: '$file'"; exit 1 ;; esac
		[ ! -e "$DEST/$file" ] || continue
		codes=$(get "$file" "$T/pkg" && get "$file.sig" "$T/pkg.sig") || true
		# A missing or damaged file is no use to devices either. Leave it
		# out: this publish is what repairs the site.
		case $codes in
			200200) ;;
			404*|200404) echo "WARNING: $file or its signature is missing from the site; not kept"; continue ;;
			*) echo "$URL/$file: HTTP $codes. Not publishing; try again."; exit 1 ;;
		esac
		if [ "$(sha256sum "$T/pkg" | cut -d' ' -f1)" != "$sha" ]; then
			echo "WARNING: $file on the site is not the one its database names; not kept"; continue
		fi
		mv "$T/pkg" "$DEST/$file"; mv "$T/pkg.sig" "$DEST/$file.sig"
		n=$((n + 1))
	done
	echo "kept from the last publish: $n packages"
fi
cat > "$SITE/index.html" <<HTML
<!DOCTYPE html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width">
<title>bravoKVM packages</title>
<p>The package repository that devices running
<a href="https://github.com/$GITHUB_REPO">bravoKVM</a> update from.</p>
<p>To install bravoKVM, get the image from the
<a href="https://github.com/$GITHUB_REPO/releases/latest">latest release</a>.</p>
</html>
HTML
echo "$SITE: $(du -sh "$SITE" | cut -f1)"
