#!/bin/bash
# Smoke test a running board over SSH: is everything a user relies on working?
#
#   scripts/smoke-test.sh [host]          host defaults to blikvm.local
#   ETH_WINDOW=60 scripts/smoke-test.sh   watch the Ethernet link longer (s)
#
# Prints PASS / WARN / FAIL per check and exits non-zero on any FAIL. Run it
# after every kernel, kvmd or image change (docs/update-runbook.md), and before
# promoting a test kernel. Uses the dev SSH key (docs/dev-loop.md); set
# SSH_OPTS to log in some other way.
#
# Video needs an HDMI source plugged in; HID and mass storage need nothing on
# the USB side (a target computer is reported, not required).
set -euo pipefail
HOST=${1:-blikvm.local}
SSH_OPTS=${SSH_OPTS:--i $HOME/.ssh/blikvm-dev -o IdentitiesOnly=yes -o UserKnownHostsFile=$HOME/.ssh/blikvm-dev.known_hosts}
# shellcheck disable=SC2086
ssh $SSH_OPTS -o ConnectTimeout=8 "root@$HOST" ETH_WINDOW="${ETH_WINDOW:-20}" bash -s <<'REMOTE'
set -uo pipefail
fails=0 warns=0
pass() { printf 'PASS  %s\n' "$*"; }
warn() { printf 'WARN  %s\n' "$*"; warns=$((warns + 1)); }
fail() { printf 'FAIL  %s\n' "$*"; fails=$((fails + 1)); }
api() { curl -s --max-time 10 --unix-socket /run/kvmd/kvmd.sock "http://localhost/$1"; }
json() { python3 -c "import json,sys; r=json.load(sys.stdin)['result']; print($1)"; }

# Ethernet carrier changes are counted over the whole run.
eth_changes0=$(cat /sys/class/net/eth0/carrier_changes 2>/dev/null || echo -1)
eth_t0=$(date +%s)

label=/etc/bravokvm-build; [ -e $label ] || label=/etc/blikvm-build   # images built before the rename
profile=$(sed -n 's/^profile=//p' $label 2>/dev/null); profile=${profile:-unknown}
echo "board: $(cat /proc/device-tree/model | tr -d '\0'), $profile image $(sed -n 's/^commit=//p' $label 2>/dev/null), kernel $(uname -r), up $(uptime -p | sed 's/^up //')"

# --- system ------------------------------------------------------------------
failed=$(systemctl --failed --no-legend --plain | awk '{print $1}' | tr '\n' ' ')
[ -z "$failed" ] && pass "no failed units" || fail "failed units: $failed"

for u in kvmd kvmd-otg kvmd-nginx kvmd-webterm kvmd-pst kvmd-nbd kvmd-janus kvmd-media bravokvm-lcd bravokvm-status-led nftables sshd systemd-networkd systemd-resolved systemd-timesyncd; do
	systemctl cat "$u" >/dev/null 2>&1 || continue
	state=$(systemctl is-active "$u")
	restarts=$(systemctl show -p NRestarts --value "$u")
	if [ "$state" != active ]; then fail "$u is $state"
	elif [ "${restarts:-0}" -gt 0 ]; then fail "$u restarted $restarts times since boot"
	fi
done
pass "services checked: kvmd, otg, nginx, webterm, pst, nbd, janus, media, LCD, status LED, firewall, sshd, network, resolver, time"

lockdown=$(grep -o '\[[a-z]*\]' /sys/kernel/security/lockdown | tr -d '[]')
case $profile/$lockdown in
	release/integrity|dev/*) pass "kernel lockdown: $lockdown ($profile image)" ;;
	*) fail "kernel lockdown is '$lockdown' on a $profile image" ;;
esac
[ "$(findmnt -no OPTIONS / | cut -d, -f1)" = ro ] && pass "root filesystem read-only" || warn "root filesystem is read-write (run 'ro')"
nft list table inet filter >/dev/null 2>&1 && pass "firewall loaded" || fail "firewall (inet filter) not loaded"
timedatectl show -p NTPSynchronized --value | grep -q yes && pass "clock synchronised" || warn "clock not synchronised yet"

# --- packages ------------------------------------------------------------------
if pacman -Q linux-blikvm-v4 kvmd-platform-blikvm-v4 >/dev/null 2>&1; then
	pass "our packages: $(pacman -Q linux-blikvm-v4 kvmd-platform-blikvm-v4 bravokvm-keyring ustreamer 2>/dev/null | paste -sd, - | sed 's/,/, /g')"
	missing=$(pacman -Qkq linux-blikvm-v4 kvmd-platform-blikvm-v4 bravokvm-keyring 2>/dev/null | wc -l)
	# Read-only root: gpg must not try to lock or update the trust database.
	v=$(gpg --homedir /etc/pacman.d/gnupg --no-auto-check-trustdb --lock-never --with-colons \
		--list-keys 294B22283CAC56F1666F809B871928224C8485AA 2>/dev/null | awk -F: '/^pub/ { print $2; exit }')
	case $v in
		f|u) pass "bravoKVM's signing key is trusted by pacman (bravokvm-keyring)" ;;
		*) fail "bravoKVM's signing key is not trusted by pacman (validity '${v:-missing}'): updates would fail" ;;
	esac
	# A key as old as the image came with it: everyone who has the image has it.
	built=$(sed -n 's/^built=//p' /etc/bravokvm-build)
	shared=$(find /etc/pacman.d/gnupg/private-keys-v1.d -type f ! -newermt "$built" 2>&1)
	[ -z "$shared" ] && pass "no shared private key in pacman's keyring" \
		|| fail "pacman's private key came with the image, so others can sign updates for this device: flash a newer image ($shared)"
	[ "$missing" = 0 ] || fail "$missing files of our packages are missing (pacman -Qk)"
	if grep -qx '\[bravokvm\]' /etc/pacman.conf && ! grep -q '^\[pikvm\]' /etc/pacman.conf; then
		pass "updates come from bravoKVM's repo ([bravokvm])"
	else
		fail "pacman.conf: no [bravokvm], or PiKVM's repo is still there (updates would skip the gate)"
	fi
	kr=$(pacman -Qlq linux-blikvm-v4 2>/dev/null | sed -n 's|^/usr/lib/modules/\([^/]*\)/$|\1|p' | head -1)
	[ "$kr" = "$(uname -r)" ] && pass "running the packaged kernel ($kr)" \
		|| warn "running kernel $(uname -r), the package's is $kr (test slot?)"
else
	warn "kernel and kvmd platform are not packages (an image from before the package repo)"
fi
grep -q '"hw:Video,0"' /etc/kvmd/janus/janus.plugin.ustreamer.jcfg \
	&& pass "Janus captures HDMI audio from the MS2131 (hw:Video,0)" \
	|| fail "Janus's audio device is not the MS2131's (hw:Video,0)"

# --- board ---------------------------------------------------------------------
f=/sys/devices/system/cpu/cpu0/cpufreq
if [ -r "$f/scaling_driver" ]; then
	pass "cpufreq: $(cat $f/scaling_driver), $(( $(cat $f/cpuinfo_min_freq) / 1000 ))-$(( $(cat $f/cpuinfo_max_freq) / 1000 )) MHz"
else
	fail "no cpufreq (CPU frequency scaling)"
fi
wd=$(systemctl show -p RuntimeWatchdogUSec --value)
[ "$wd" != 0 ] && [ -e /dev/watchdog0 ] && pass "hardware watchdog fed by systemd ($wd)" || fail "watchdog not in use"
# The driver only probes behind the IOMMU (patch 0126), so the device node
# existing means the IOMMU is on.
ve=$(dmesg | grep -m1 -E 'sun50i-ve .*(IOMMU|refusing)' | sed 's/^\[[^]]*\] //')
if [ -c /dev/sun50i-ve ] && [ "$(stat -c %G:%a /dev/sun50i-ve)" = kvmd:660 ]; then
	pass "video engine: /dev/sun50i-ve (kvmd, 0660), ${ve:-probe line not in dmesg}"
else
	fail "video engine: no /dev/sun50i-ve or wrong owner (${ve:-no probe line})"
fi
[ "$(cat /sys/class/rtc/rtc0/name 2>/dev/null)" = "rtc-pcf8563 1-0051" ] \
	&& pass "RTC: rtc0 is the battery-backed PCF8563 ($(cat /sys/class/rtc/rtc0/date) $(cat /sys/class/rtc/rtc0/time))" \
	|| fail "RTC: rtc0 is not the PCF8563 ($(cat /sys/class/rtc/rtc0/name 2>/dev/null))"
enc=$(v4l2-ctl -d /dev/video11 --info 2>/dev/null | sed -n 's/.*Card type *: //p')
[ "$enc" = "sun50i-ve H.264 encoder" ] && pass "H.264 encoder: /dev/video11" \
	|| fail "H.264 encoder: /dev/video11 missing or not the video engine (${enc:-no device})"

# --- kvmd ----------------------------------------------------------------------
if info=$(api "info?fields=health") && [ "$(echo "$info" | json "r['health']['throttling']['raw_flags']" 2>/dev/null)" = 0 ]; then
	pass "kvmd API answers; CPU $(echo "$info" | json "round(r['health']['temp']['cpu'])") C, not throttled"
else
	fail "kvmd API: /info failed or the CPU is throttled: $(echo "${info:-no answer}" | head -c 200)"
fi
# Not errors for us: ustreamer's note that the MS2131 has no JPEG quality
# control, and an idle streamer refusing a snapshot.
errors=$(journalctl -b -u kvmd --no-pager -o cat 2>/dev/null | grep ERROR | grep -vE "HW encoding quality|Can't connect to streamer" || true)
[ -z "$errors" ] && pass "no kvmd errors this boot" \
	|| warn "kvmd logged $(echo "$errors" | wc -l) errors this boot, last: $(echo "$errors" | tail -1 | cut -c1-120)"

hid=$(api hid | json "r['online'] and r['keyboard']['online'] and r['mouse']['online']" 2>/dev/null || echo False)
udc=$(cat /sys/class/udc/*/state 2>/dev/null)
if [ "$hid" = True ]; then pass "USB keyboard and mouse online"
elif [ "$udc" = suspended ]; then warn "keyboard and mouse offline: the target is asleep (a key press wakes it)"
else fail "HID offline"
fi
msd=$(api msd | json "r['enabled'] and r['online']" 2>/dev/null || echo False)
[ "$msd" = True ] && pass "mass storage online" || fail "mass storage offline"
[ "$udc" = configured ] && echo "info  target computer connected (USB $udc)" || echo "info  no target computer on USB ($udc)"

# The display must recognise the default passwords as kvmd and passwd store
# them. Tried on temporary files, so the board's own passwords do not matter.
# The hash is of the default root password, "root".
if out=$(python3 -B -c '
import os, subprocess, tempfile
from kvmd.crypto import KvmdHtpasswdFile
lcd = {"__name__": "lcd"}
exec(open("/usr/lib/blikvm/lcd").read(), lcd)
default = "$y$j9T$bravokvmsmoketest0$BV5khZE49JnCdHSLpM8MaTocunBoHGvJGCa6J1dtl72"
with tempfile.TemporaryDirectory() as tmp:
    lcd["HTPASSWD"] = os.path.join(tmp, "htpasswd")
    lcd["ROOT_PASSWORD"] = os.path.join(tmp, "root-password")
    shadow = os.path.join(tmp, "shadow")
    for web, stored, warning in (
        ("admin", default, "Default passwords!"),
        ("admin", default[:-1] + "x", "Default web password!"),
        ("changed", default, "Default root password!"),
        ("changed", "!" + default, ""),
    ):
        f = KvmdHtpasswdFile(lcd["HTPASSWD"], new=True)
        f.set_password("admin", web)
        f.save()
        with open(shadow, "w") as f:
            f.write("root:" + stored + ":20000::::::\n")
        subprocess.run(["/usr/lib/blikvm/default-root-password", shadow, lcd["ROOT_PASSWORD"]], check=True)
        got = lcd["password_warning"]()
        assert got == warning, "expected %r, got %r" % (warning, got)
' 2>&1) && [ -s /run/bravokvm-root-password ]; then pass "display: warns while the web UI or root password is the default"
else fail "display: default-password warning does not work: $(echo "${out:-no /run/bravokvm-root-password}" | tail -1)"
fi

# Video: snapshots if the streamer is running for a viewer (it then holds the
# capture device), else frames straight from the device. Ten of them: ustreamer
# without our patch 0002 answers most, and hangs on some.
streaming() { [ "$(api streamer | json "r['streamer'] is not None" 2>/dev/null)" = True ]; }
good=0
if streaming; then
	for _ in 1 2 3 4 5 6 7 8 9 10; do
		code=$(curl -s -o /tmp/smoke-snap.jpg -w '%{http_code}' --max-time 10 --unix-socket /run/kvmd/kvmd.sock "http://localhost/streamer/snapshot?allow_offline=0")
		[ "$code" = 200 ] && [ "$(head -c 2 /tmp/smoke-snap.jpg | od -An -tx1 | tr -d ' ')" = ffd8 ] && good=$((good + 1))
	done
fi
if [ "$good" = 10 ]; then
	pass "video: 10 of 10 snapshots from the running streamer, the last $(stat -c %s /tmp/smoke-snap.jpg) bytes"
elif streaming; then
	fail "video: only $good of 10 snapshots from the running streamer (HDMI source plugged in?)"
else
	out=$(timeout 15 v4l2-ctl -d /dev/kvmd-video --stream-mmap --stream-count=30 --stream-to=/dev/null 2>&1 | tr -cd '<' | wc -c)
	[ "$out" -ge 30 ] && pass "video: 30 frames read from /dev/kvmd-video" \
		|| fail "video: only $out of 30 frames from /dev/kvmd-video (HDMI source plugged in?)"
fi
rm -f /tmp/smoke-snap.jpg

# --- network -------------------------------------------------------------------
left=$(( ETH_WINDOW - ($(date +%s) - eth_t0) ))
if [ "$left" -gt 0 ]; then
	echo "info  watching the Ethernet link for another ${left}s (ETH_WINDOW=$ETH_WINDOW) ..."
	sleep "$left"
fi
eth_changes1=$(cat /sys/class/net/eth0/carrier_changes 2>/dev/null || echo -1)
if [ "$(cat /sys/class/net/eth0/operstate 2>/dev/null)" != up ]; then
	fail "eth0 is $(cat /sys/class/net/eth0/operstate 2>/dev/null || echo missing)"
elif [ "$eth_changes1" != "$eth_changes0" ]; then
	fail "eth0 link changed $((eth_changes1 - eth_changes0)) times in ${ETH_WINDOW}s"
else
	pass "eth0 up at $(cat /sys/class/net/eth0/speed) Mb/s, no link changes in ${ETH_WINDOW}s ($eth_changes1 since boot)"
fi

echo "result: $fails failed, $warns warnings"
[ "$fails" = 0 ]
REMOTE
