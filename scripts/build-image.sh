#!/bin/bash
# Assemble the microSD image from the built rootfs and U-Boot.
#
#   build-image.sh         release image -> out/bravokvm-blikvm-v4.img.xz
#   build-image.sh --dev   dev image     -> out/bravokvm-blikvm-v4-dev.img.xz
#
# Release (the default): exactly the rootfs. PiKVM's default credentials,
# kernel lockdown, one boot entry. After assembly the image is mounted and
# checked; the build fails if any dev piece is found.
#
# Dev: the rootfs plus, in the image copy only (the shared rootfs never holds
# secrets):
#   - rootfs/dev-overlay/: test boot slot without lockdown, key-only SSH, mii-dump
#   - SSH key(s) from AUTHORIZED_KEYS, default local/authorized_keys
#   - random root and web-admin passwords, kept in out/credentials.txt and
#     reused by later dev builds
#   - local/pikvm.txt appended to /boot/pikvm.txt (e.g. Wi-Fi credentials)
# Never publish a dev image.
#
# Layout (MBR, PiKVM-compatible labels):
#   8 KiB      U-Boot SPL + U-Boot + BL31 (raw, before the first partition)
#   MBR disk ID 0xb1c4b004: the kernel finds root by PARTUUID=b1c4b004-03
#   p1  FAT32  PIBOOT  256 MiB  /boot  (Image, DTB, extlinux.conf, pikvm.txt)
#   p2  ext4   PIPST   256 MiB  /var/lib/kvmd/pst
#   p3  ext4   PIROOT    4 GiB  /
#   p4  ext4   PIMSD   rest     /var/lib/kvmd/msd (grown to the card on first boot)
set -euo pipefail
if [ "$(id -u)" != 0 ]; then
	exec sudo WORK="${WORK:-$HOME/blikvm-work}" OWNER="$(id -u):$(id -g)" \
		AUTHORIZED_KEYS="${AUTHORIZED_KEYS:-}" bash "$0" "$@"
fi
. "$(dirname "$0")/common.sh"
PROFILE=release
for a in "$@"; do
	case $a in
		--dev) PROFILE=dev ;;
		*) echo "unknown option $a" >&2; exit 2 ;;
	esac
done
ROOT=$WORK/rootfs
NAME=bravokvm-blikvm-v4; [ $PROFILE = dev ] && NAME=bravokvm-blikvm-v4-dev
IMG=$OUT/$NAME.img
MNT=$WORK/mnt
[ -d "$ROOT/usr/lib/kvmd" ] || { echo "run build-rootfs.sh first"; exit 1; }
[ -f "$ROOT/usr/lib/kvmd/main.yaml" ] \
	|| { echo "$ROOT is a base rootfs, without our packages: run build-packages.sh, then build-rootfs.sh"; exit 1; }
GIT="git -c safe.directory=* -C $REPO"
COMMIT=$($GIT rev-parse --short=12 HEAD 2>/dev/null || echo unknown)
$GIT diff --quiet HEAD 2>/dev/null || COMMIT="$COMMIT-dirty"

log "creating $IMG ($PROFILE)"
rm -f "$IMG" "$IMG.xz" "$IMG.xz.sha256"; truncate -s 4868MiB "$IMG"   # 256 MiB MSD; grown on first boot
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

if [ $PROFILE = dev ]; then
	log "dev pieces"
	rsync -r -l --perms --times --no-owner --no-group --exclude='/boot/' "$REPO/rootfs/dev-overlay/" "$MNT/"
	cp -r "$REPO/rootfs/dev-overlay/boot/." "$MNT/boot/"
	KEYS=${AUTHORIZED_KEYS:-$REPO/local/authorized_keys}
	if [ -s "$KEYS" ]; then
		install -d -m700 "$MNT/root/.ssh"
		install -m600 "$KEYS" "$MNT/root/.ssh/authorized_keys"
		echo "SSH key(s) from $KEYS"
	else
		echo "WARNING: no SSH key ($KEYS): SSH login is impossible on this dev image"
	fi
	CRED=$OUT/credentials.txt
	if [ ! -s "$CRED" ]; then
		umask 077
		printf 'root (serial console): %s\nweb UI admin: %s\n' \
			"$(head -c 18 /dev/urandom | base64 | tr -d '/+=')" \
			"$(head -c 18 /dev/urandom | base64 | tr -d '/+=')" > "$CRED"
		umask 022
		echo "new random passwords in $CRED"
	fi
	echo "root:$(sed -n 's/^root (serial console): //p' "$CRED")" | chroot "$MNT" chpasswd
	sed -n 's/^web UI admin: //p' "$CRED" | chroot "$MNT" kvmd-htpasswd set --read-stdin admin >/dev/null
	sed -i "\$d" "$MNT/etc/kvmd/ipmipasswd"
	echo "admin:$(head -c 18 /dev/urandom | base64 | tr -d '/+=')" >> "$MNT/etc/kvmd/ipmipasswd"
	echo "passwords from $CRED"
	if [ -f "$REPO/local/pikvm.txt" ]; then
		{ echo; cat "$REPO/local/pikvm.txt"; } >> "$MNT/boot/pikvm.txt"
		echo "appended local/pikvm.txt ($(grep -cE '^[A-Z_0-9]+=' "$REPO/local/pikvm.txt") settings)"
	fi
fi

printf 'profile=%s\ncommit=%s\nbuilt=%s\n' "$PROFILE" "$COMMIT" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$MNT/etc/bravokvm-build"
cat "$MNT/etc/bravokvm-build"

mount "${LOOP}p2" "$MNT/var/lib/kvmd/pst"
mount "${LOOP}p4" "$MNT/var/lib/kvmd/msd"
chroot "$MNT" chown kvmd-pst:kvmd-pst /var/lib/kvmd/pst
chroot "$MNT" chown kvmd:kvmd /var/lib/kvmd/msd
df -h "$MNT" "$MNT/boot" | sed 's|'"$MNT"'|/|'

if [ $PROFILE = release ]; then
	log "release check"
	bad=
	fail() { echo "FAIL: $*"; bad=1; }
	[ -s "$MNT/root/.ssh/authorized_keys" ] && fail "root has authorized SSH keys"
	grep -vqE '^[[:space:]]*(#.*)?$|^FIRST_BOOT=1$' "$MNT/boot/pikvm.txt" && fail "pikvm.txt has settings beyond FIRST_BOOT=1"
	grep -rqsE 'WIFI_(ESSID|PASSWD)=' "$MNT/boot" "$MNT/etc/kvmd" && fail "Wi-Fi settings present"
	grep -q '^label test' "$MNT/boot/extlinux/extlinux.conf" && fail "test boot entry present"
	[ -e "$MNT/boot/test" ] && fail "test boot slot present"
	grep -q 'lockdown=integrity' "$MNT/boot/extlinux/extlinux.conf" || fail "kernel lockdown not on the boot line"
	grep -q 'debugfs=off' "$MNT/boot/extlinux/extlinux.conf" || fail "debugfs not off on the boot line"
	# U-Boot: any "menu" or "prompt 1" line shows a prompt, which with "timeout 0" waits forever.
	grep -qE '^[[:space:]]*timeout[[:space:]]+0' "$MNT/boot/extlinux/extlinux.conf" \
		&& grep -qiE '^[[:space:]]*(menu|prompt[[:space:]]+[1-9])' "$MNT/boot/extlinux/extlinux.conf" \
		&& fail "extlinux.conf: a menu or prompt with timeout 0 waits for a key forever"
	[ -e "$MNT/etc/ssh/sshd_config.d/10-dev-keys-only.conf" ] && fail "dev sshd config present"
	[ -e "$MNT/usr/local/bin/mii-dump" ] && fail "dev tool mii-dump present"
	ls "$MNT"/etc/ssh/ssh_host_*_key >/dev/null 2>&1 && fail "SSH host keys baked into the image"
	ls "$MNT"/etc/kvmd/nginx/ssl/* >/dev/null 2>&1 && fail "TLS keys baked into the image"
	[ -s "$MNT/etc/machine-id" ] && fail "machine-id set"
	[ -n "$(find "$MNT/etc/pacman.d/gnupg" -path '*/private-keys-v1.d/*')" ] \
		&& fail "pacman's private key baked into the image: anyone could sign updates for every device"
	grep -q '^PermitRootLogin yes' "$MNT/etc/ssh/sshd_config" || fail "sshd does not match PiKVM (PermitRootLogin yes)"
	grep -q '^profile=release$' "$MNT/etc/bravokvm-build" || fail "build label is not release"
	# Our package repo's key must be in the keyring and trusted (validity f/u),
	# or devices could never take updates from it.
	gpg --homedir "$MNT/etc/pacman.d/gnupg" --no-auto-check-trustdb --lock-never --with-colons \
		--list-keys "$BRAVOKVM_KEY_FPR" 2>/dev/null | awk -F: '/^pub/ { print $2 }' | grep -q '^[fu]$' \
		|| fail "bravoKVM package key $BRAVOKVM_KEY_FPR not trusted in pacman's keyring"
	# Every package of packages/ at the version it builds at now
	# (build-packages.sh), with all its files.
	for d in "$REPO"/packages/*/; do
		name=$(basename "$d")
		ver=$(pkg_version "$name" 2>/dev/null) || ver=unknown
		[ "$(chroot "$MNT" pacman -Q "$name" 2>/dev/null)" = "$name $ver" ] \
			|| fail "$name is not bravoKVM's $ver (run build-packages.sh, then build-rootfs.sh)"
		chroot "$MNT" pacman -Qkq "$name" | grep . && fail "$name: files missing (above)"
	done
	[ -s "$MNT/boot/Image" ] && [ -s "$MNT/boot/sun50i-h616-blikvm-v4.dtb" ] || fail "no kernel or DTB in /boot"
	# Updates come from our repo, never straight from PiKVM's.
	grep -qx '\[bravokvm\]' "$MNT/etc/pacman.conf" && grep -qx "Server = $BRAVOKVM_REPO_URL" "$MNT/etc/pacman.conf" \
		|| fail "pacman.conf has no [bravokvm] repo at $BRAVOKVM_REPO_URL"
	grep -q '^\[pikvm\]' "$MNT/etc/pacman.conf" && fail "pacman.conf still has PiKVM's repo (updates would skip the gate)"
	grep -q '"hw:Video,0"' "$MNT/etc/kvmd/janus/janus.plugin.ustreamer.jcfg" || fail "Janus does not capture HDMI audio from the MS2131 (rootfs/overlay)"
	grep -qs 'Modified by bravoKVM' "$MNT/usr/share/kvmd/web/index.html" || fail "web UI not rebranded"
	if [ -n "$bad" ]; then
		umount -R "$MNT"; losetup -d "$LOOP"; trap - EXIT; rm -f "$IMG"
		echo "release check failed: image deleted"; exit 1
	fi
	echo "release check passed"
fi
sync
umount -R "$MNT"

log "writing U-Boot at 8 KiB"
dd if="$OUT/u-boot-sunxi-with-spl.bin" of="$LOOP" bs=1024 seek=8 conv=notrunc,fsync status=none
losetup -d "$LOOP"; trap - EXIT

log "compressing"
xz -T0 -6 -f -k "$IMG"
(cd "$OUT" && sha256sum "$NAME.img.xz" | tee "$NAME.img.xz.sha256")
ls -lh "$IMG" "$IMG.xz"
chown "$OWNER" "$OUT"/*
