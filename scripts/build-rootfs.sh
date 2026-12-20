#!/bin/bash
# Build the root filesystem: Arch Linux ARM + PiKVM kvmd + our packages
# (packages/: kernel, kvmd platform, patched ustreamer) + rootfs/overlay.
# Runs as root inside the build VM.
#
#   build-rootfs.sh            pinned: install exactly the packages recorded in
#                              rootfs/packages.lock, from the local package store
#   build-rootfs.sh --refresh  online: take the current ALARM tarball and the
#                              current Arch Linux ARM + PiKVM packages, then
#                              write a new lock to out/packages.lock
#   build-rootfs.sh --lock-only  write out/packages.lock from the existing
#                              rootfs, without rebuilding (bootstrap/repair)
#
# The VM sees the repo read-only, so a new lock lands in out/. Copy it into
# the repo and commit it:
#   limactl copy builder:blikvm-work/out/packages.lock rootfs/packages.lock
#
# The rootfs holds no secrets and no dev pieces. Credentials are PiKVM's
# defaults (root/root, web admin/admin, IPMI admin/admin), overridable here
# with ROOT_PASSWD, WEBUI_ADMIN_PASSWD and IPMI_ADMIN_PASSWD, as in PiKVM's
# own build. build-image.sh adds the dev pieces to dev images only.
set -euo pipefail
if [ "$(id -u)" != 0 ]; then
	exec sudo WORK="${WORK:-$HOME/blikvm-work}" OWNER="$(id -u):$(id -g)" \
		ROOT_PASSWD="${ROOT_PASSWD:-}" WEBUI_ADMIN_PASSWD="${WEBUI_ADMIN_PASSWD:-}" \
		IPMI_ADMIN_PASSWD="${IPMI_ADMIN_PASSWD:-}" bash "$0" "$@"
fi
. "$(dirname "$0")/common.sh"
REFRESH= LOCK_ONLY=
for a in "$@"; do
	case $a in
		--refresh) REFRESH=1 ;;
		--lock-only) LOCK_ONLY=1 ;;
		*) echo "unknown option $a" >&2; exit 2 ;;
	esac
done
ROOT=$WORK/rootfs
DL=$WORK/dl
STORE=$WORK/pkgcache          # every package file ever downloaded (pacman cache)
LOCK=$REPO/rootfs/packages.lock
TARBALL=$DL/$(basename "$ALARM_URL")
mkdir -p "$DL" "$STORE"

# packages.lock: one line per installed package with its file in the
# store and sha256, or "-" when it came unchanged from the tarball.
write_lock() {
	{
		echo "# Pinned package set for build-rootfs.sh. Regenerate with --refresh."
		echo "# tarball <file> <sha256> | pkg <name> <version> <file|-> <sha256|->"
		echo "tarball $(basename "$TARBALL") $1"
		chroot "$ROOT" pacman -Q | while read -r n v; do
			f=
			for c in "$STORE/$n-$v-aarch64.pkg.tar."* "$STORE/$n-$v-any.pkg.tar."*; do
				case $c in *.sig|*'*') continue ;; esac
				[ -f "$c" ] && { f=$c; break; }
			done
			if [ -n "$f" ]; then
				echo "pkg $n $v $(basename "$f") $(sha256sum "$f" | cut -d' ' -f1)"
			else
				echo "pkg $n $v - -"
			fi
		done
	} > "$OUT/packages.lock"
	chown "$OWNER" "$OUT/packages.lock"
	echo "$(grep -c '^pkg ' "$OUT/packages.lock") packages, $(grep -c '^pkg .* - -$' "$OUT/packages.lock") from the tarball"
	echo "new lock: $OUT/packages.lock (copy it to rootfs/packages.lock and commit)"
}
if [ -n "$LOCK_ONLY" ]; then
	[ -d "$ROOT/usr/lib/kvmd" ] || { echo "no rootfs to lock"; exit 1; }
	write_lock "$(sha256sum "$TARBALL" | cut -d' ' -f1)"
	exit 0
fi
[ -n "$REFRESH" ] || [ -f "$LOCK" ] || { echo "no $LOCK: run with --refresh once"; exit 1; }

log "Arch Linux ARM tarball"
if [ -n "$REFRESH" ]; then
	curl -fL --retry 3 -o "$TARBALL.new" "$ALARM_URL"
	curl -fsL --retry 3 -o "$TARBALL.sig" "$ALARM_URL.sig"
	export GNUPGHOME; GNUPGHOME=$(mktemp -d)
	gpg --batch --quiet --keyserver hkps://keyserver.ubuntu.com --recv-keys "$ALARM_KEY_FPR"
	gpg --batch --status-fd 1 --verify "$TARBALL.sig" "$TARBALL.new" 2>/dev/null \
		| grep -q "VALIDSIG $ALARM_KEY_FPR" || { echo "ALARM tarball signature check FAILED"; exit 1; }
	echo "signature OK ($ALARM_KEY_FPR)"
	rm -rf "$GNUPGHOME"
	mv "$TARBALL.new" "$TARBALL"
	TARBALL_SHA=$(sha256sum "$TARBALL" | cut -d' ' -f1)
else
	TARBALL_SHA=$(awk '$1 == "tarball" { print $3 }' "$LOCK")
	[ -f "$TARBALL" ] || { echo "missing $TARBALL (pinned sha256 $TARBALL_SHA)"; exit 1; }
	echo "$TARBALL_SHA  $TARBALL" | sha256sum -c --quiet || { echo "tarball does not match packages.lock"; exit 1; }
	echo "tarball matches packages.lock"
fi

log "unpacking into $ROOT"
rm -rf "$ROOT"; mkdir -p "$ROOT"
bsdtar -xpf "$TARBALL" -C "$ROOT"

# Firmware for hardware the v4 does not have is never extracted. The v4
# needs only the RTL8723DS Wi-Fi (rtw88) and Bluetooth (rtl_bt) files.
# The last matching pattern wins, so the "!" lines keep those.
sed -i '/^\[options\]/a NoExtract = usr/lib/firmware/rtw89/* usr/lib/firmware/rtl_nic/* usr/lib/firmware/rtlwifi/* usr/lib/firmware/realtek/* usr/lib/firmware/rtw88/* usr/lib/firmware/rtl_bt/* !usr/lib/firmware/rtw88/rtw8723d* !usr/lib/firmware/rtl_bt/rtl8723d*' \
	"$ROOT/etc/pacman.conf"

# The store doubles as the pacman cache, and a bind mount lets arch-chroot
# see the rootfs as a mount point.
mount --bind "$ROOT" "$ROOT"
mount --bind "$STORE" "$ROOT/var/cache/pacman/pkg"
trap 'umount -R "$ROOT" 2>/dev/null || true' EXIT
# Fallback mirror after ALARM's geo-DNS default.
echo 'Server = http://mi.us.mirror.archlinuxarm.org/$arch/$repo' >> "$ROOT/etc/pacman.d/mirrorlist"

PACMAN="pacman"
if [ -z "$REFRESH" ]; then
	log "pinned package set from packages.lock"
	# Check every pinned file against its recorded sha256, then serve the
	# set as a local repo. The hashes in git are the trust anchor here: the
	# files were signature-checked by pacman when they were first downloaded.
	SNAP=$STORE/.snapshot
	rm -rf "$SNAP"; mkdir -p "$SNAP"
	awk '$1 == "pkg" && $4 != "-" { print $5 "  " $4 }' "$LOCK" > "$SNAP/SHA256SUMS"
	(cd "$STORE" && sha256sum -c --quiet "$SNAP/SHA256SUMS") \
		|| { echo "pinned package files missing or altered (see above)"; exit 1; }
	awk '$1 == "pkg" && $4 != "-" { print $4 }' "$LOCK" | while read -r f; do ln "$STORE/$f" "$SNAP/$f"; done
	echo "$(ls "$SNAP" | grep -c '\.pkg\.tar\.') pinned package files verified"
	# Same [options] (NoExtract etc.), but the snapshot as the only repo.
	awk '/^\[/ && $0 != "[options]" { exit } { print }' "$ROOT/etc/pacman.conf" > "$ROOT/etc/pacman-snapshot.conf"
	printf '\n[blikvm-snapshot]\nSigLevel = Never\nServer = file:///var/cache/pacman/pkg/.snapshot\n' >> "$ROOT/etc/pacman-snapshot.conf"
	PACMAN="pacman --config /etc/pacman-snapshot.conf"
fi

# Our package signing key: the file in the repo must be the pinned key.
KEYFILE=$REPO/keys/bravokvm-packages.asc
gpg --show-keys --with-colons "$KEYFILE" | awk -F: '/^pub/ { p = 1; next } p && /^fpr/ { print $10; exit }' \
	| grep -qx "$BRAVOKVM_KEY_FPR" || { echo "$KEYFILE is not the pinned key $BRAVOKVM_KEY_FPR"; exit 1; }
install -m644 "$KEYFILE" "$ROOT/root/bravokvm-packages.asc"

log "packages (chroot)"
arch-chroot "$ROOT" /bin/bash -euo pipefail -s "$PIKVM_REPO_URL" "$PIKVM_KEY_FPR" "$PACMAN" "$REFRESH" "$BRAVOKVM_KEY_FPR" <<'CHROOT'
PIKVM_REPO_URL=$1; PIKVM_KEY_FPR=$2; PACMAN=$3; REFRESH=$4; BRAVOKVM_KEY_FPR=$5
retry() { for i in 1 2 3; do "$@" && return 0; echo "retry $i: $*"; sleep 10; done; return 1; }
sed -i -e 's/^#DisableSandbox/DisableSandbox/' -e 's/^CheckSpace/#CheckSpace/' /etc/pacman.conf
if [ -f /etc/pacman-snapshot.conf ]; then
	sed -i -e 's/^#DisableSandbox/DisableSandbox/' -e 's/^CheckSpace/#CheckSpace/' /etc/pacman-snapshot.conf
	repo-add -q /var/cache/pacman/pkg/.snapshot/blikvm-snapshot.db.tar.gz /var/cache/pacman/pkg/.snapshot/*.pkg.tar.*
fi
pacman-key --init >/dev/null
pacman-key --populate archlinuxarm >/dev/null
# The image keeps PiKVM's repo and key so `pacman -Syu` works on the device.
pacman-key --keyserver hkps://keyserver.ubuntu.com:443 -r "$PIKVM_KEY_FPR" >/dev/null
gpg --homedir /etc/pacman.d/gnupg --with-colons --list-keys "$PIKVM_KEY_FPR" \
	| grep -q "^fpr:::::::::$PIKVM_KEY_FPR:" || { echo "PiKVM key fingerprint mismatch"; exit 1; }
pacman-key --lsign-key "$PIKVM_KEY_FPR" >/dev/null
# bravoKVM's package key, trusted like PiKVM's.
pacman-key --add /root/bravokvm-packages.asc >/dev/null
gpg --homedir /etc/pacman.d/gnupg --with-colons --list-keys "$BRAVOKVM_KEY_FPR" \
	| grep -q "^fpr:::::::::$BRAVOKVM_KEY_FPR:" || { echo "bravoKVM key fingerprint mismatch"; exit 1; }
pacman-key --lsign-key "$BRAVOKVM_KEY_FPR" >/dev/null
rm -f /root/bravokvm-packages.asc
printf '\n[pikvm]\nServer = %s\nSigLevel = Required DatabaseOptional\n' "$PIKVM_REPO_URL" >> /etc/pacman.conf
if [ -n "$REFRESH" ]; then retry $PACMAN --noconfirm -Syu; else $PACMAN --noconfirm -Syu; fi
# Our kernel replaces Arch's; drop firmware for hardware the v4 does not have.
$PACMAN --noconfirm -Rns linux-aarch64 || true
# Which linux-firmware packages exist depends on the tarball's age (one
# package, or split ones after an upgrade): remove whatever is installed,
# including Realtek, which is reinstalled below so NoExtract takes effect.
FW=$(pacman -Qq | grep -E '^linux-firmware' | grep -vx linux-firmware-whence || true)
[ -z "$FW" ] || $PACMAN --noconfirm -Rdd $FW >/dev/null
rm -f /boot/config.txt /boot/cmdline.txt /boot/initramfs-linux*.img   # Pi / Arch-kernel leftovers
PKGS="kvmd kvmd-webterm pikvm-os-ro openssh sudo vim htop usbutils v4l-utils i2c-tools iw wireless-regdb ethtool nftables linux-firmware-realtek"
if [ -n "$REFRESH" ]; then retry $PACMAN --noconfirm --needed -S $PKGS; else $PACMAN --noconfirm --needed -S $PKGS; fi
echo "PiKVM key verified: $PIKVM_KEY_FPR"
echo "bravoKVM key trusted: $BRAVOKVM_KEY_FPR"
CHROOT
rm -rf "$STORE/.snapshot" "$ROOT/etc/pacman-snapshot.conf"
rm -f "$ROOT"/var/lib/pacman/sync/blikvm-snapshot.*

if [ -n "$REFRESH" ]; then
	log "writing rootfs/packages.lock"
	write_lock "$TARBALL_SHA"
else
	log "checking the result against packages.lock"
	diff <(awk '$1 == "pkg" { print $2, $3 }' "$LOCK") <(chroot "$ROOT" pacman -Q) \
		|| { echo "installed package set differs from packages.lock"; exit 1; }
	echo "installed set matches packages.lock exactly"
fi

# Our own and patched packages (packages/*/PKGBUILD), built by
# build-packages.sh from this rootfs. They replace or add to the pinned set,
# so they come after the lock check. On a first build they do not exist yet:
# this rootfs is then only the base build-packages.sh needs. Run it, then
# this script again.
log "bravoKVM packages (packages/)"
OURS=()
for d in "$REPO"/packages/*/; do
	name=$(basename "$d")
	ver=$(pkg_version "$name" 2>/dev/null) || ver=
	f=$(ls "$OUT/packages/$name-$ver-"*.pkg.tar.* 2>/dev/null | head -1) || true   # none on a first build
	if [ -z "$ver" ] || [ -z "$f" ]; then
		echo "WARNING: $name ${ver:-(no kernel build)} not built: run scripts/build-packages.sh, then this script again"
		OURS=(); break
	fi
	OURS+=("$f")
done
if [ ${#OURS[@]} -gt 0 ]; then
	mkdir -p "$ROOT/root/pkgs"
	cp "${OURS[@]}" "$ROOT/root/pkgs/"
	# Together: the platform depends on the kernel and on our ustreamer.
	arch-chroot "$ROOT" sh -c 'pacman --noconfirm -U /root/pkgs/*'
	rm -rf "$ROOT/root/pkgs"
	for f in "${OURS[@]}"; do echo "installed ${f##*/} (sha256 $(sha256sum "$f" | cut -c1-16)...)"; done
fi

# Changes to other packages' files: kvmd's Janus config (audio), nftables'
# ruleset, fstab, hostname, pikvm.txt. All are configuration (backup files)
# of their packages, so updates keep them and leave the new one as .pacnew.
# --no-owner/--no-group: new files become root-owned; existing dirs keep theirs.
log "overlay"
rsync -r -l --perms --times --no-owner --no-group "$REPO/rootfs/overlay/" "$ROOT/"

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
# The tarball ships a default "alarm" user with a known password (PiKVM removes it too).
userdel -r -f alarm 2>/dev/null || true
rm -f /etc/systemd/network/en.network /etc/systemd/network/eth.network
# kvmd's install hook writes a Raspberry Pi /boot/config.txt; unused here.
rm -f /boot/config.txt /boot/cmdline.txt
ln -sf /dev/null /etc/systemd/network/99-default.link   # keep eth0/wlan0 names
mkdir -p /var/lib/private /var/lib/kvmd/pst /var/lib/kvmd/msd
chmod 700 /var/lib/private
systemd-sysusers   # our users (usr/lib/sysusers.d/bravokvm.conf)
# kvmd-janus (WebRTC) and kvmd-media carry the H.264 stream (and audio).
# Our own units are enabled by kvmd-platform-blikvm-v4's install script.
systemctl enable sshd systemd-networkd systemd-resolved systemd-timesyncd nftables \
	kvmd-bootconfig kvmd kvmd-pst kvmd-nginx kvmd-webterm kvmd-otg kvmd-nbd \
	kvmd-janus kvmd-media >/dev/null
systemctl mask systemd-random-seed systemd-update-done man-db.service man-db.timer \
	dirmngr@etc-pacman.d-gnupg.socket gpg-agent@etc-pacman.d-gnupg.socket \
	gpg-agent-browser@etc-pacman.d-gnupg.socket gpg-agent-extra@etc-pacman.d-gnupg.socket \
	gpg-agent-ssh@etc-pacman.d-gnupg.socket keyboxd@etc-pacman.d-gnupg.socket >/dev/null
CHROOT

umount "$ROOT/var/cache/pacman/pkg"; umount "$ROOT"; trap - EXIT

# Without our packages (a first build) this rootfs is only the base that
# build-packages.sh builds in. What follows needs them: kvmd-htpasswd reads
# /usr/lib/kvmd/main.yaml, which kvmd-platform-blikvm-v4 installs.
if [ ${#OURS[@]} -eq 0 ]; then
	log "base rootfs only"
	echo "Our packages are not built yet: this rootfs is the base scripts/build-packages.sh"
	echo "needs, not an image's. Run build-packages.sh, then this script again."
	exit 0
fi

log "credentials and SSH (PiKVM defaults)"
echo "root:${ROOT_PASSWD:-root}" | chroot "$ROOT" chpasswd
echo "${WEBUI_ADMIN_PASSWD:-admin}" | chroot "$ROOT" kvmd-htpasswd set --read-stdin admin >/dev/null
sed -i "\$d" "$ROOT/etc/kvmd/ipmipasswd"
echo "admin:${IPMI_ADMIN_PASSWD:-admin}" >> "$ROOT/etc/kvmd/ipmipasswd"
echo "PermitRootLogin yes" >> "$ROOT/etc/ssh/sshd_config"   # as PiKVM's build does
[ -n "$ROOT_PASSWD$WEBUI_ADMIN_PASSWD$IPMI_ADMIN_PASSWD" ] && echo "custom passwords set" \
	|| echo "default passwords: root/root, web admin/admin (change them after first boot)"

if [ ${#OURS[@]} -gt 0 ]; then
	# kvmd-platform-blikvm-v4's pacman hook ran scripts/rebrand.py.
	grep -rqs 'Modified by bravoKVM' "$ROOT/usr/share/kvmd/web/index.html" \
		|| { echo "the web UI is not rebranded (bravokvm-rebrand.hook)"; exit 1; }
	echo "branding: bravoKVM (rebranded by the platform package's hook)"
	ls "$ROOT/usr/lib/modules"
fi

# Devices update from bravoKVM's repo instead of PiKVM's: our packages, and
# PiKVM's at the versions this lock pins (scripts/build-repo.sh), so a kvmd
# that needs an unported kernel change never reaches a device untested.
# Packages from Arch Linux ARM come from its mirrors, as on PiKVM.
log "pacman.conf: [pikvm] -> [bravokvm]"
sed -i '/^\[pikvm\]$/,$d' "$ROOT/etc/pacman.conf"
printf '[bravokvm]\nServer = %s\nSigLevel = Required\n' "$BRAVOKVM_REPO_URL" >> "$ROOT/etc/pacman.conf"

log "cleanup"
rm -rf "$ROOT"/var/cache/pacman/pkg/* "$ROOT"/etc/ssh/ssh_host_*_key* \
	"$ROOT"/etc/kvmd/nginx/ssl/* "$ROOT"/etc/kvmd/vnc/ssl/*
: > "$ROOT/etc/machine-id"
chroot "$ROOT" pacman -Q > "$OUT/rootfs-packages.txt"
du -sh --exclude=proc --exclude=sys "$ROOT" | tee "$OUT/rootfs-size.txt"
chown "$OWNER" "$OUT"/*
