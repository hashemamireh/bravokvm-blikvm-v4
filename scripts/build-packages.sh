#!/bin/bash
# Build bravoKVM's own and patched Arch packages (packages/<name>/PKGBUILD)
# for aarch64, with makepkg as an unprivileged user in a build chroot made
# from the built rootfs. Output: $WORK/out/packages/*.pkg.tar.*
#
#   scripts/build-packages.sh [name ...]     default: every packages/*/
#
# The chroot is the image's own package set plus base-devel, so a package
# links against the libraries the image has. If installing the compilers
# would change glibc (the mirror has moved past packages.lock), the build
# stops: rebuild the rootfs with --refresh first.
set -euo pipefail
if [ "$(id -u)" != 0 ]; then
	exec sudo WORK="${WORK:-$HOME/blikvm-work}" bash "$0" "$@"
fi
. "$(dirname "$0")/common.sh"
ROOT=$WORK/rootfs
CH=$WORK/pkgchroot
DEST=$OUT/packages
[ -d "$ROOT/usr/lib/kvmd" ] || { echo "run build-rootfs.sh first"; exit 1; }

names=("$@")
if [ ${#names[@]} -eq 0 ]; then
	for d in "$REPO"/packages/*/; do names+=("$(basename "$d")"); done
fi

if [ ! -x "$CH/usr/bin/gcc" ]; then
	log "build chroot: rootfs + base-devel"
	[ -e "$CH" ] || cp -a "$ROOT" "$CH"
	glibc=$(chroot "$CH" pacman -Q glibc)
	mount --bind "$CH" "$CH"
	trap 'umount -R "$CH" 2>/dev/null || true' EXIT
	arch-chroot "$CH" /bin/bash -euo pipefail -c '
		pacman --noconfirm -Sy --needed base-devel git >/dev/null
		useradd -m pkgbuild 2>/dev/null || true
		echo "pkgbuild ALL=(root) NOPASSWD: /usr/bin/pacman" > /etc/sudoers.d/pkgbuild'
	umount -R "$CH"; trap - EXIT
	[ "$(chroot "$CH" pacman -Q glibc)" = "$glibc" ] \
		|| { echo "glibc changed in the build chroot ($glibc -> $(chroot "$CH" pacman -Q glibc))"; exit 1; }
fi

mkdir -p "$DEST" "$CH/work/out"
mount --bind "$CH" "$CH"
mount --bind "$DEST" "$CH/work/out"
trap 'umount -R "$CH" 2>/dev/null || true' EXIT
for name in "${names[@]}"; do
	log "$name"
	[ -f "$REPO/packages/$name/PKGBUILD" ] || { echo "no packages/$name/PKGBUILD"; exit 1; }
	work=$CH/work/src/$name
	mkdir -p "$work"
	rsync -a --delete "$REPO/packages/$name/" "$work/"
	arch-chroot "$CH" chown -R pkgbuild: /work/src /work/out
	arch-chroot "$CH" runuser -u pkgbuild -- bash -c \
		"cd /work/src/$name && PKGDEST=/work/out makepkg --syncdeps --noconfirm --cleanbuild --force"
done
umount -R "$CH"; trap - EXIT
chown -R "$(stat -c %u:%g "$OUT")" "$DEST"
ls -l "$DEST"
