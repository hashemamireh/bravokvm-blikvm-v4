#!/bin/bash
# Stage bravoKVM's package repo, [bravokvm], the repo devices update from,
# in $WORK/out/repo/:
#   - our packages (packages/, built by build-packages.sh), unsigned: the
#     publish workflow signs them (scripts/repo-index.sh)
#   - PiKVM's packages at the versions rootfs/packages.lock pins, with
#     PiKVM's own signatures. This is the gate: devices get a new kvmd only
#     once a lock with it has passed the smoke test on a board.
# Devices take Arch Linux ARM's packages from its own mirrors, as on PiKVM.
#
# Every file gets its GitHub asset name (asset_name in common.sh), since the
# repo is served from a GitHub release. $WORK/out/repo-pikvm.txt lists the
# PiKVM packages, for comparing locks (scripts/lock-diff.sh).
set -euo pipefail
if [ "$(id -u)" != 0 ]; then
	exec sudo WORK="${WORK:-$HOME/blikvm-work}" OWNER="$(id -u):$(id -g)" bash "$0" "$@"
fi
. "$(dirname "$0")/common.sh"
ROOT=$WORK/rootfs
STORE=$WORK/pkgcache
LOCK=$REPO/rootfs/packages.lock
DEST=$OUT/repo
[ -d "$ROOT/etc/pacman.d/gnupg" ] || { echo "run build-rootfs.sh first"; exit 1; }
rm -rf "$DEST"; mkdir -p "$DEST"
add() { # file [signature]
	local n; n=$(asset_name "${1##*/}")
	cp "$1" "$DEST/$n"
	[ -z "${2:-}" ] || cp "$2" "$DEST/$n.sig"
}

log "our packages"
for d in "$REPO"/packages/*/; do
	name=$(basename "$d")
	ver=$(pkg_version "$name")
	f=$(ls "$OUT/packages/$name-$ver-"*.pkg.tar.* 2>/dev/null | grep -v '\.sig$' | head -1) || true
	[ -n "$f" ] || { echo "$name $ver is not built (scripts/build-packages.sh)"; exit 1; }
	add "$f"
	echo "$name $ver"
done

log "PiKVM's packages, as packages.lock pins them"
# A package is PiKVM's if PiKVM's key signed it: the store keeps each
# package's signature as pacman downloaded it.
GNUPGHOME=$(mktemp -d); export GNUPGHOME
trap 'rm -rf "$GNUPGHOME"' EXIT
chroot "$ROOT" gpg --homedir /etc/pacman.d/gnupg --no-auto-check-trustdb --lock-never \
	--export "$PIKVM_KEY_FPR" 2>/dev/null | gpg --batch --quiet --import
: > "$OUT/repo-pikvm.txt"
while read -r _ name ver file sha; do
	[ "$file" != - ] && [ -f "$STORE/$file.sig" ] || continue
	[ ! -d "$REPO/packages/$name" ] || continue   # ours replaces it (ustreamer)
	# (gpg fails for every other key: it has only PiKVM's)
	signer=$(gpg --batch --status-fd 1 --verify "$STORE/$file.sig" "$STORE/$file" 2>/dev/null \
		| awk '$2 == "VALIDSIG" { print $NF }' || true)
	[ "$signer" = "$PIKVM_KEY_FPR" ] || continue
	echo "$sha  $STORE/$file" | sha256sum -c --quiet || { echo "$file does not match packages.lock"; exit 1; }
	add "$STORE/$file" "$STORE/$file.sig"
	echo "$name $ver" | tee -a "$OUT/repo-pikvm.txt"
done < <(grep '^pkg ' "$LOCK")
for must in kvmd kvmd-webterm pikvm-os-ro janus-gateway-pikvm; do
	grep -q "^$must " "$OUT/repo-pikvm.txt" || { echo "$must is missing: is the package store complete?"; exit 1; }
done

chown -R "$OWNER" "$DEST" "$OUT/repo-pikvm.txt"
echo "$(ls "$DEST" | grep -vc '\.sig$') packages in $DEST ($(du -sh "$DEST" | cut -f1))"
