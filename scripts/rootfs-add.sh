#!/bin/bash
# Refresh an already built rootfs without rebuilding it from scratch: install
# our packages as build-packages.sh last built them, lay the overlay over it
# again, and add any packages named. Follow with build-image.sh.
# Packages added this way are not in rootfs/packages.lock: for a release,
# add them to build-rootfs.sh and run it with --refresh.
#   scripts/rootfs-add.sh [package ...]
set -euo pipefail
if [ "$(id -u)" != 0 ]; then
	exec sudo WORK="${WORK:-$HOME/blikvm-work}" bash "$0" "$@"
fi
. "$(dirname "$0")/common.sh"
ROOT=$WORK/rootfs
[ -d "$ROOT/usr/lib/kvmd" ] || { echo "run build-rootfs.sh first"; exit 1; }
mkdir -p "$WORK/pkgcache"
mount --bind "$ROOT" "$ROOT"
mount --bind "$WORK/pkgcache" "$ROOT/var/cache/pacman/pkg"
trap 'umount -R "$ROOT" 2>/dev/null || true' EXIT
log "our packages (packages/)"
mkdir -p "$ROOT/root/pkgs"
for d in "$REPO"/packages/*/; do
	name=$(basename "$d")
	ver=$(pkg_version "$name" 2>/dev/null) || ver=
	f=$(ls "$OUT/packages/$name-$ver-"*.pkg.tar.* 2>/dev/null | head -1) || true
	if [ -n "$ver" ] && [ -n "$f" ]; then cp "$f" "$ROOT/root/pkgs/"; else echo "skipped: $name ${ver:-} not built"; fi
done
if ls "$ROOT"/root/pkgs/* >/dev/null 2>&1; then
	arch-chroot "$ROOT" sh -c 'pacman --noconfirm -U /root/pkgs/*'
fi
rm -rf "$ROOT/root/pkgs"
log "overlay"
rsync -r -l --perms --times --no-owner --no-group "$REPO/rootfs/overlay/" "$ROOT/"
if [ $# -gt 0 ]; then
	log "packages: $*"
	arch-chroot "$ROOT" pacman --noconfirm --needed -S "$@"
fi
umount "$ROOT/var/cache/pacman/pkg"; umount "$ROOT"; trap - EXIT
chroot "$ROOT" pacman -Q > "$OUT/rootfs-packages.txt"
