#!/bin/bash
# Build the root filesystem: Arch Linux ARM + PiKVM kvmd + our v4 overlay,
# with our kernel and modules. Runs as root inside the build VM.
#   AUTHORIZED_KEYS=/path/to/key.pub  optional: SSH public key(s) for root
set -euo pipefail
if [ "$(id -u)" != 0 ]; then
	exec sudo WORK="${WORK:-$HOME/blikvm-work}" AUTHORIZED_KEYS="${AUTHORIZED_KEYS:-}" \
		OWNER="$(id -u):$(id -g)" bash "$0" "$@"
fi
. "$(dirname "$0")/common.sh"
ROOT=$WORK/rootfs
DL=$WORK/dl
mkdir -p "$DL"

log "Arch Linux ARM tarball"
TARBALL=$DL/$(basename "$ALARM_URL")
[ -f "$TARBALL" ] || curl -fL --retry 3 -o "$TARBALL" "$ALARM_URL"
curl -fsL --retry 3 -o "$TARBALL.sig" "$ALARM_URL.sig"
export GNUPGHOME; GNUPGHOME=$(mktemp -d)
gpg --batch --quiet --keyserver hkps://keyserver.ubuntu.com --recv-keys "$ALARM_KEY_FPR"
gpg --batch --status-fd 1 --verify "$TARBALL.sig" "$TARBALL" 2>/dev/null \
	| grep -q "VALIDSIG $ALARM_KEY_FPR" || { echo "ALARM tarball signature check FAILED"; exit 1; }
echo "signature OK ($ALARM_KEY_FPR)"
sha256sum "$TARBALL" | tee "$OUT/alarm-tarball.sha256"
rm -rf "$GNUPGHOME"

log "unpacking into $ROOT"
rm -rf "$ROOT"; mkdir -p "$ROOT"
bsdtar -xpf "$TARBALL" -C "$ROOT"

log "overlay"
# --no-owner/--no-group: new files become root-owned; existing dirs keep theirs.
rsync -r -l --perms --times --no-owner --no-group "$REPO/rootfs/overlay/" "$ROOT/"
chmod 750 "$ROOT/etc/sudoers.d"; chmod 440 "$ROOT/etc/sudoers.d/99_kvmd"
chmod 444 "$ROOT/usr/lib/kvmd/platform"

# Persistent package cache across builds (also survives flaky mirrors), and
# a bind mount so arch-chroot sees the rootfs as a mount point.
mkdir -p "$WORK/pkgcache"
mount --bind "$ROOT" "$ROOT"
mount --bind "$WORK/pkgcache" "$ROOT/var/cache/pacman/pkg"
trap 'umount -R "$ROOT" 2>/dev/null || true' EXIT
# Fallback mirror after ALARM's geo-DNS default.
echo 'Server = http://mi.us.mirror.archlinuxarm.org/$arch/$repo' >> "$ROOT/etc/pacman.d/mirrorlist"

log "packages (chroot)"
arch-chroot "$ROOT" /bin/bash -euo pipefail -s "$PIKVM_REPO_URL" "$PIKVM_KEY_FPR" <<'CHROOT'
PIKVM_REPO_URL=$1; PIKVM_KEY_FPR=$2
retry() { for i in 1 2 3; do "$@" && return 0; echo "retry $i: $*"; sleep 10; done; return 1; }
sed -i -e 's/^#DisableSandbox/DisableSandbox/' -e 's/^CheckSpace/#CheckSpace/' /etc/pacman.conf
pacman-key --init >/dev/null
pacman-key --populate archlinuxarm >/dev/null
pacman-key --keyserver hkps://keyserver.ubuntu.com:443 -r "$PIKVM_KEY_FPR" >/dev/null
gpg --homedir /etc/pacman.d/gnupg --with-colons --list-keys "$PIKVM_KEY_FPR" \
	| grep -q "^fpr:::::::::$PIKVM_KEY_FPR:" || { echo "PiKVM key fingerprint mismatch"; exit 1; }
pacman-key --lsign-key "$PIKVM_KEY_FPR" >/dev/null
printf '\n[pikvm]\nServer = %s\nSigLevel = Required DatabaseOptional\n' "$PIKVM_REPO_URL" >> /etc/pacman.conf
retry pacman --noconfirm -Syu
# Our kernel replaces Arch's; drop firmware for hardware the v4 does not have
# (keep linux-firmware-realtek: RTL8723DS Wi-Fi/BT).
pacman --noconfirm -Rns linux-aarch64 || true
pacman --noconfirm -Rdd linux-firmware linux-firmware-amd linux-firmware-amdgpu \
	linux-firmware-atheros linux-firmware-broadcom linux-firmware-cirrus linux-firmware-intel \
	linux-firmware-mediatek linux-firmware-nvidia linux-firmware-other linux-firmware-radeon \
	linux-firmware-ti >/dev/null
rm -f /boot/config.txt /boot/cmdline.txt /boot/initramfs-linux*.img   # Pi / Arch-kernel leftovers
retry pacman --noconfirm --needed -S kvmd kvmd-webterm pikvm-os-ro openssh sudo \
	vim htop usbutils v4l-utils i2c-tools iw wireless-regdb ethtool
echo "PiKVM key verified: $PIKVM_KEY_FPR"
CHROOT

log "system setup (chroot)"
arch-chroot "$ROOT" /bin/bash -euo pipefail -s <<'CHROOT'
# Files the PiKVM platform package would install, taken from kvmd's own copy.
C=/usr/share/kvmd/configs.default
install -DTm644 $C/os/sysctl.conf /usr/lib/sysctl.d/99-kvmd.conf
install -DTm644 $C/os/udev/common.rules /usr/lib/udev/rules.d/99-kvmd-common.rules
install -DTm444 $C/kvmd/edid/_no-1920x1200.hex /etc/kvmd/switch-edid.hex
echo 'en_US.UTF-8 UTF-8' > /etc/locale.gen && locale-gen >/dev/null
echo 'LANG=en_US.UTF-8' > /etc/locale.conf
ln -sf /usr/share/zoneinfo/UTC /etc/localtime
# The tarball ships a default "alarm" user with a known password.
userdel -r -f alarm 2>/dev/null || true
rm -f /etc/systemd/network/en.network /etc/systemd/network/eth.network
# kvmd's install hook writes a Raspberry Pi /boot/config.txt; unused here.
rm -f /boot/config.txt /boot/cmdline.txt
ln -sf /dev/null /etc/systemd/network/99-default.link   # keep eth0/wlan0 names
mkdir -p /var/lib/private /var/lib/kvmd/pst /var/lib/kvmd/msd
chmod 700 /var/lib/private
systemctl enable sshd systemd-networkd systemd-resolved systemd-timesyncd \
	kvmd-bootconfig kvmd kvmd-pst kvmd-nginx kvmd-webterm kvmd-otg kvmd-nbd >/dev/null
systemctl mask systemd-random-seed systemd-update-done man-db.service man-db.timer \
	dirmngr@etc-pacman.d-gnupg.socket gpg-agent@etc-pacman.d-gnupg.socket \
	gpg-agent-browser@etc-pacman.d-gnupg.socket gpg-agent-extra@etc-pacman.d-gnupg.socket \
	gpg-agent-ssh@etc-pacman.d-gnupg.socket keyboxd@etc-pacman.d-gnupg.socket >/dev/null
CHROOT

umount "$ROOT/var/cache/pacman/pkg"; umount "$ROOT"; trap - EXIT

log "credentials"
ROOT_PW=$(head -c 18 /dev/urandom | base64 | tr -d '/+=')
ADMIN_PW=$(head -c 18 /dev/urandom | base64 | tr -d '/+=')
echo "root:$ROOT_PW" | chroot "$ROOT" chpasswd
echo "$ADMIN_PW" | chroot "$ROOT" kvmd-htpasswd set --read-stdin admin >/dev/null
# IPMI is not enabled; still replace the default admin password.
sed -i "\$d" "$ROOT/etc/kvmd/ipmipasswd"
echo "admin:$(head -c 18 /dev/urandom | base64 | tr -d '/+=')" >> "$ROOT/etc/kvmd/ipmipasswd"
umask 077
printf 'root (serial console): %s\nweb UI admin: %s\n' "$ROOT_PW" "$ADMIN_PW" > "$OUT/credentials.txt"
umask 022
if [ -n "$AUTHORIZED_KEYS" ]; then
	install -d -m700 "$ROOT/root/.ssh"
	install -m600 "$AUTHORIZED_KEYS" "$ROOT/root/.ssh/authorized_keys"
	echo "installed SSH key(s) from $AUTHORIZED_KEYS"
else
	echo "no AUTHORIZED_KEYS given: SSH login stays impossible until a key is added"
fi

log "kernel"
cp "$OUT/Image" "$OUT/sun50i-h616-blikvm-v4.dtb" "$ROOT/boot/"
make -s -C "$SRC/linux" O="$WORK/build/linux" INSTALL_MOD_PATH="$ROOT" INSTALL_MOD_STRIP=1 modules_install
ls "$ROOT/usr/lib/modules"

log "cleanup"
rm -rf "$ROOT"/var/cache/pacman/pkg/* "$ROOT"/etc/ssh/ssh_host_*_key* \
	"$ROOT"/etc/kvmd/nginx/ssl/* "$ROOT"/etc/kvmd/vnc/ssl/*
: > "$ROOT/etc/machine-id"
chroot "$ROOT" pacman -Q > "$OUT/rootfs-packages.txt"
du -sh --exclude=proc --exclude=sys "$ROOT" | tee "$OUT/rootfs-size.txt"
chown "$OWNER" "$OUT"/*
