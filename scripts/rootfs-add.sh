#!/bin/bash
# Add packages and refresh the overlay in an already built rootfs, without
# rebuilding it from scratch. Follow with build-image.sh.
#   scripts/rootfs-add.sh [package ...]
set -euo pipefail
if [ "$(id -u)" != 0 ]; then
	exec sudo WORK="${WORK:-$HOME/blikvm-work}" AUTHORIZED_KEYS="${AUTHORIZED_KEYS:-}" bash "$0" "$@"
fi
. "$(dirname "$0")/common.sh"
ROOT=$WORK/rootfs
[ -d "$ROOT/usr/lib/kvmd" ] || { echo "run build-rootfs.sh first"; exit 1; }
log "overlay"
rsync -r -l --perms --times --no-owner --no-group "$REPO/rootfs/overlay/" "$ROOT/"
if [ -n "${AUTHORIZED_KEYS:-}" ]; then
	install -d -m700 "$ROOT/root/.ssh"
	install -m600 "$AUTHORIZED_KEYS" "$ROOT/root/.ssh/authorized_keys"
	echo "authorized_keys <- $AUTHORIZED_KEYS"
fi
if [ $# -gt 0 ]; then
	log "packages: $*"
	mkdir -p "$WORK/pkgcache"
	mount --bind "$ROOT" "$ROOT"
	mount --bind "$WORK/pkgcache" "$ROOT/var/cache/pacman/pkg"
	trap 'umount -R "$ROOT" 2>/dev/null || true' EXIT
	arch-chroot "$ROOT" pacman --noconfirm --needed -S "$@"
	umount "$ROOT/var/cache/pacman/pkg"; umount "$ROOT"; trap - EXIT
	chroot "$ROOT" pacman -Q > "$OUT/rootfs-packages.txt"
fi
