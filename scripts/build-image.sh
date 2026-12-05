#!/bin/bash
# Assemble the microSD image from the built rootfs and U-Boot.
# Layout (MBR, PiKVM-compatible labels):
#   8 KiB      U-Boot SPL + U-Boot + BL31 (raw, before the first partition)
#   MBR disk ID 0xb1c4b004: the kernel finds root by PARTUUID=b1c4b004-03
#   p1  FAT32  PIBOOT  256 MiB  /boot  (Image, DTB, extlinux.conf, pikvm.txt)
#   p2  ext4   PIPST   256 MiB  /var/lib/kvmd/pst
#   p3  ext4   PIROOT    4 GiB  /
#   p4  ext4   PIMSD   rest     /var/lib/kvmd/msd (grown to the card on first boot)
set -euo pipefail
if [ "$(id -u)" != 0 ]; then
	exec sudo WORK="${WORK:-$HOME/blikvm-work}" OWNER="$(id -u):$(id -g)" bash "$0" "$@"
fi
. "$(dirname "$0")/common.sh"
ROOT=$WORK/rootfs
IMG=$OUT/blikvm-v4-open.img
MNT=$WORK/mnt
[ -d "$ROOT/usr/lib/kvmd" ] || { echo "run build-rootfs.sh first"; exit 1; }

log "creating $IMG"
rm -f "$IMG"; truncate -s 4868MiB "$IMG"   # 256 MiB MSD; grown to the card on first boot
sfdisk --quiet "$IMG" <<'PT'
label: dos
label-id: 0xb1c4b004
start=4MiB, size=256MiB, type=c, bootable
start=260MiB, size=256MiB, type=83
start=516MiB, size=4GiB, type=83
start=4612MiB, type=83
PT
LOOP=$(losetup --find --show --partscan "$IMG")
cleanup() {
	umount -R "$MNT" 2>/dev/null || true
	losetup -d "$LOOP" 2>/dev/null || true
}
trap cleanup EXIT
mkfs.vfat -F 32 -n PIBOOT "${LOOP}p1" >/dev/null
mkfs.ext4 -q -L PIPST -m 0 "${LOOP}p2"
mkfs.ext4 -q -L PIROOT "${LOOP}p3"
mkfs.ext4 -q -L PIMSD -m 0 "${LOOP}p4"

log "copying rootfs"
mkdir -p "$MNT"
mount "${LOOP}p3" "$MNT"
rsync -aHAX --numeric-ids --exclude='/boot/*' "$ROOT/" "$MNT/"
mount "${LOOP}p1" "$MNT/boot"
cp -r "$ROOT/boot/." "$MNT/boot/"
cp "$REPO/rootfs/overlay/boot/extlinux/extlinux.conf" "$MNT/boot/extlinux/"   # always the repo's current one
# Optional local first-boot settings (gitignored): local/pikvm.txt is appended
# to /boot/pikvm.txt, which kvmd-bootconfig applies on first boot and deletes.
if [ -f "$REPO/local/pikvm.txt" ]; then
	{ echo; cat "$REPO/local/pikvm.txt"; } >> "$MNT/boot/pikvm.txt"
	echo "appended local/pikvm.txt ($(grep -cE '^[A-Z_0-9]+=' "$REPO/local/pikvm.txt") settings)"
fi
mount "${LOOP}p2" "$MNT/var/lib/kvmd/pst"
mount "${LOOP}p4" "$MNT/var/lib/kvmd/msd"
chroot "$MNT" chown kvmd-pst:kvmd-pst /var/lib/kvmd/pst
chroot "$MNT" chown kvmd:kvmd /var/lib/kvmd/msd
df -h "$MNT" "$MNT/boot" | sed 's|'"$MNT"'|/|'
ls "$MNT/boot" "$MNT/boot/extlinux"
sync
umount -R "$MNT"

log "writing U-Boot at 8 KiB"
dd if="$OUT/u-boot-sunxi-with-spl.bin" of="$LOOP" bs=1024 seek=8 conv=notrunc,fsync status=none
losetup -d "$LOOP"; trap - EXIT

log "compressing"
xz -T0 -6 -f -k "$IMG"
sha256sum "$IMG.xz" | tee "$IMG.xz.sha256"
ls -lh "$IMG" "$IMG.xz"
chown "$OWNER" "$OUT"/*
