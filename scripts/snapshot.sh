#!/bin/bash
# A lock's snapshot: every file rootfs/packages.lock pins (the Arch Linux ARM
# tarball and each package, with its signature), as the assets of the GitHub
# release "snapshot-<id>", <id> being the start of the lock's sha256. Arch
# Linux ARM keeps only current packages, so a build without a local copy
# (CI) fetches a lock's files from there. build-rootfs.sh checks every file
# against the lock's hashes either way.
#
#   snapshot.sh id [lock]       print the release tag
#   snapshot.sh fetch [lock]    download what $WORK/dl and $WORK/pkgcache lack
#   snapshot.sh upload [lock]   upload them from there (gh; needs GH_TOKEN or
#                               gh's login, and the files: a build of the lock)
set -euo pipefail
. "$(dirname "$0")/common.sh"
CMD=${1:?usage: snapshot.sh id|fetch|upload [lock]}
LOCK=${2:-$REPO/rootfs/packages.lock}
DL=$WORK/dl
STORE=$WORK/pkgcache
TAG=snapshot-$(sha256sum "$LOCK" | cut -c1-12)
TARBALL=$(awk '$1 == "tarball" { print $2 }' "$LOCK")
TARBALL_SHA=$(awk '$1 == "tarball" { print $3 }' "$LOCK")
mkdir -p "$DL" "$STORE"
# sha256sum -c of the checks on stdin, printing only failures, on Linux and
# macOS (whose sha256sum has no --quiet and needs "-" for stdin).
sums_ok() { local out; out=$(sha256sum -c -) || { echo "$out" | grep -v ': OK$'; return 1; }; }
# local path, then asset name, for every file of the lock
files() {
	echo "$DL/$TARBALL"; echo "$DL/$TARBALL.sig"
	awk '$1 == "pkg" && $4 != "-" { print $4 }' "$LOCK" | while read -r f; do
		echo "$STORE/$f"; echo "$STORE/$f.sig"
	done
}

case $CMD in
id) echo "$TAG" ;;
fetch)
	n=0
	while read -r path; do
		[ -s "$path" ] && continue
		if ! curl -fsSL --retry 3 -o "$path.part" "$BRAVOKVM_RELEASES/$TAG/$(asset_name "${path##*/}")"; then
			rm -f "$path.part"
			case $path in *.sig) continue ;; esac   # a lock may pin a file without one
			echo "missing from $TAG: ${path##*/}"; exit 1
		fi
		mv "$path.part" "$path"; n=$((n + 1))
	done < <(files)
	echo "$TARBALL_SHA  $DL/$TARBALL" | sums_ok
	awk '$1 == "pkg" && $4 != "-" { print $5 "  " $4 }' "$LOCK" | (cd "$STORE" && sums_ok)
	echo "$TAG: fetched $n files; the store has every file of the lock, hashes match"
	;;
upload)
	GH="gh --repo $GITHUB_REPO"
	echo "$TARBALL_SHA  $DL/$TARBALL" | sums_ok
	awk '$1 == "pkg" && $4 != "-" { print $5 "  " $4 }' "$LOCK" | (cd "$STORE" && sums_ok)
	$GH release view "$TAG" >/dev/null 2>&1 || $GH release create "$TAG" --prerelease \
		--title "Package snapshot $TAG" --notes "Every file that rootfs/packages.lock (sha256 $(sha256sum "$LOCK" | cut -d' ' -f1)) pins: the Arch Linux ARM tarball and the packages from Arch Linux ARM and PiKVM, unchanged, with their signatures. Builds fetch them from here (scripts/snapshot.sh). Their complete sources: scripts/gather-sources.sh in the project's repository."
	have=$($GH release view "$TAG" --json assets --jq '.assets[].name')
	up=$(mktemp -d)
	trap 'rm -rf "$up"' EXIT
	while read -r path; do
		name=$(asset_name "${path##*/}")
		[ -f "$path" ] || { echo "no $path (only .sig files may be missing)"; case $path in *.sig) continue ;; *) exit 1 ;; esac; }
		echo "$have" | grep -qxF "$name" && continue
		ln -s "$path" "$up/$name"
	done < <(files)
	n=$(ls "$up" | wc -l)
	(cd "$up" && ls | xargs -n 25 $GH release upload "$TAG")
	echo "$TAG: uploaded $n files"
	;;
*) echo "usage: snapshot.sh id|fetch|upload [lock]" >&2; exit 2 ;;
esac
