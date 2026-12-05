#!/bin/bash
# Replace the kernel, DTB and modules in an already built rootfs with the
# current build-kernel.sh output. Much faster than rerunning build-rootfs.sh
# when only the kernel or device tree changed. Follow with build-image.sh.
set -euo pipefail
if [ "$(id -u)" != 0 ]; then
	exec sudo WORK="${WORK:-$HOME/blikvm-work}" bash "$0" "$@"
fi
. "$(dirname "$0")/common.sh"
ROOT=$WORK/rootfs
[ -d "$ROOT/usr/lib/kvmd" ] || { echo "run build-rootfs.sh first"; exit 1; }
log "kernel $(cat "$OUT/kernelrelease") into $ROOT"
rm -rf "$ROOT"/usr/lib/modules/*
cp "$OUT/Image" "$OUT/sun50i-h616-blikvm-v4.dtb" "$ROOT/boot/"
make -s -C "$SRC/linux" O="$WORK/build/linux" INSTALL_MOD_PATH="$ROOT" INSTALL_MOD_STRIP=1 modules_install
ls "$ROOT/usr/lib/modules"
