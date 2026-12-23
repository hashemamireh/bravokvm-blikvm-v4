#!/bin/bash
# Build bravoKVM's own and patched Arch packages (packages/<name>/PKGBUILD)
# for aarch64, with makepkg as an unprivileged user in a build chroot made
# from the built rootfs. Output: $WORK/out/packages/*.pkg.tar.*
#
#   linux-blikvm-v4          packages the kernel build-kernel.sh built
#   kvmd-platform-blikvm-v4  packages/kvmd-platform-blikvm-v4/files
#   bravokvm-keyring         keys/bravokvm-packages.asc, the pinned key
#   others                   built from source by their PKGBUILD
#
#   scripts/build-packages.sh [name ...]     default: every packages/*/
#
# The chroot is the image's own package set plus base-devel, so a package
# links against the libraries the image has. If installing the compilers
# would change glibc (the mirror has moved past packages.lock), the build
# stops: rebuild the rootfs with --refresh first.
set -euo pipefail
if [ "$(id -u)" != 0 ]; then
	# CCACHE_DIR keeps the kernel's CC as it was built (common.sh); root
	# compiles nothing here, and CCACHE_DISABLE keeps it out of the cache.
	exec sudo WORK="${WORK:-$HOME/blikvm-work}" CCACHE_DIR="${CCACHE_DIR:-}" CCACHE_DISABLE=1 bash "$0" "$@"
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
	# Our own repo is not for building (and may not exist yet).
	sed -i '/^\[bravokvm\]$/,$d' "$CH/etc/pacman.conf"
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
	ver=$(pkg_version "$name") || { echo "no version for $name"; exit 1; }
	deps=--syncdeps
	case $name in
		linux-blikvm-v4)
			# The kernel's build, staged for its PKGBUILD. modules_install
			# strips and then signs the modules.
			[ "$(cat "$OUT/kernelrelease")" = "$(make -s -C "$SRC/linux" O="$WORK/build/linux" CC="$KCC" kernelrelease)" ] \
				|| { echo "out/kernelrelease is not the kernel tree's: run build-kernel.sh"; exit 1; }
			[ "$(cat "$OUT/linux-inputs" 2>/dev/null)" = "$(git_count $LINUX_INPUTS)" ] \
				|| { echo "the kernel's inputs changed since it was built: run build-kernel.sh"; exit 1; }
			kr=$(cat "$OUT/kernelrelease")
			stage=$(mktemp -d)
			make -s -C "$SRC/linux" O="$WORK/build/linux" CC="$KCC" INSTALL_MOD_PATH="$stage" INSTALL_MOD_STRIP=1 modules_install
			mods=$(find "$stage" -maxdepth 4 -type d -path "*/lib/modules/$kr")
			[ -n "$mods" ] || { echo "modules_install left no lib/modules/$kr"; exit 1; }
			mkdir -p "$work/prebuilt/modules"
			mv "$mods" "$work/prebuilt/modules/"
			rm -rf "$stage"
			cp "$OUT/Image" "$OUT/sun50i-h616-blikvm-v4.dtb" "$OUT/kernelrelease" "$work/prebuilt/"
			deps=--nodeps ;;
		kvmd-platform-blikvm-v4)
			mkdir -p "$work/prebuilt"
			cp "$REPO/scripts/rebrand.py" "$work/prebuilt/"
			cp -r "$REPO/branding/web" "$work/prebuilt/branding"
			deps=--nodeps ;;   # its dependencies are runtime ones, some of them ours
		bravokvm-keyring)
			# Only the key versions.env pins goes to devices.
			key=$REPO/keys/bravokvm-packages.asc
			gpg --show-keys --with-colons "$key" | awk -F: '/^pub/ { p = 1; next } p && /^fpr/ { print $10; exit }' \
				| grep -qx "$BRAVOKVM_KEY_FPR" || { echo "$key is not the pinned key $BRAVOKVM_KEY_FPR"; exit 1; }
			mkdir -p "$work/prebuilt"
			cp "$key" "$work/prebuilt/"
			deps=--nodeps ;;
	esac
	echo "version $ver"
	rm -f "$DEST/$name-"[0-9]*.pkg.tar.*   # older builds of it
	arch-chroot "$CH" chown -R pkgbuild: /work/src /work/out
	arch-chroot "$CH" runuser -u pkgbuild -- env BRAVOKVM_PKGVER="$ver" BRAVOKVM_KEY_FPR="$BRAVOKVM_KEY_FPR" bash -c \
		"cd /work/src/$name && PKGDEST=/work/out makepkg $deps --noconfirm --cleanbuild --force"
	rm -rf "$work/prebuilt"
done
umount -R "$CH"; trap - EXIT
chown -R "$(stat -c %u:%g "$OUT")" "$DEST"
ls -l "$DEST"
