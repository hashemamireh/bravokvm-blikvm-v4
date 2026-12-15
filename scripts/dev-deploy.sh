#!/bin/bash
# Development loop (runs on the Mac): push the build VM's latest kernel + DTB
# to the board's test boot slot over SSH, make it the default, and reboot.
#
#   scripts/dev-deploy.sh [options] [host]      host defaults to blikvm.local
#     --modules     also install the build's kernel modules (kernel changes)
#     --dtb-only    push only the device tree (keep the test slot's Image)
#     --promote     copy the test slot over the known-good entry instead
#     --good        switch the default back to the known-good entry
#     --no-reboot   stage only
#
# Recovery if the test kernel does not come up: at the U-Boot menu choose 1
# (scripts/uart-send '1\n' within 3 s), or run --good once the board is back.
# Needs the dev key from docs/dev-loop.md (~/.ssh/blikvm-dev).
set -euo pipefail
HOST=blikvm.local MODULES= DTB_ONLY= PROMOTE= GOOD= REBOOT=1
for a in "$@"; do
	case $a in
		--modules) MODULES=1 ;;
		--dtb-only) DTB_ONLY=1 ;;
		--promote) PROMOTE=1 ;;
		--good) GOOD=1 ;;
		--no-reboot) REBOOT= ;;
		-*) echo "unknown option $a" >&2; exit 2 ;;
		*) HOST=$a ;;
	esac
done
KEY=${BLIKVM_KEY:-$HOME/.ssh/blikvm-dev}
SSHOPTS=(-i "$KEY" -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new
	-o UserKnownHostsFile="$HOME/.ssh/blikvm-dev.known_hosts" -o ConnectTimeout=10)
remote() { ssh "${SSHOPTS[@]}" "root@$HOST" "$@"; }
DTB=sun50i-h616-blikvm-v4.dtb
EXT=/boot/extlinux/extlinux.conf

if [ -n "$GOOD$PROMOTE" ]; then
	if [ -n "$PROMOTE" ]; then
		remote "set -e; rw >/dev/null; cp /boot/test/Image /boot/test/$DTB /boot/; sed -i 's/^default .*/default blikvm/' $EXT; sync; ro >/dev/null 2>&1 || echo 'note: root still busy, staying rw until the reboot'"
		echo "promoted the test slot to the known-good entry"
	else
		remote "set -e; rw >/dev/null; sed -i 's/^default .*/default blikvm/' $EXT; sync; ro >/dev/null 2>&1 || echo 'note: root still busy, staying rw until the reboot'"
		echo "default boot entry: blikvm (known-good)"
	fi
	[ -n "$REBOOT" ] && { remote 'systemctl reboot' || true; echo "rebooting $HOST"; }
	exit 0
fi

VMOUT=$(limactl shell builder -- sh -c 'echo $HOME')/blikvm-work/out
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
FILES="$DTB"; [ -n "$DTB_ONLY" ] || FILES="Image $DTB"
for f in $FILES; do limactl copy "builder:$VMOUT/$f" "$TMP/$f"; done
echo "kernel $(limactl shell builder -- cat "$VMOUT/kernelrelease"), files: $FILES"

remote "rw >/dev/null && mkdir -p /boot/test"
for f in $FILES; do scp -q "${SSHOPTS[@]}" "$TMP/$f" "root@$HOST:/boot/test/$f"; done
if [ -n "$MODULES" ]; then
	echo "installing modules"
	limactl shell builder -- bash -c 'set -e; T=$(mktemp -d); make -s -C ~/blikvm-work/src/linux O=~/blikvm-work/build/linux INSTALL_MOD_PATH=$T INSTALL_MOD_STRIP=1 modules_install; tar -C $T/lib/modules -cz .; rm -rf $T' \
		| remote 'tar -C /usr/lib/modules -xz && depmod -a $(ls /usr/lib/modules | tail -1)'
	# Both boot slots share one module directory (same kernel version). A
	# module the new kernel has built in but the old one left on disk would
	# still be loaded as a dependency and fail ("exports duplicate symbol"),
	# e.g. videobuf2 under uvcvideo: move such files to /root/stale-modules-*
	# (move them back if you return to the known-good kernel for long).
	remote 'V=$(ls /usr/lib/modules | tail -1); cd /usr/lib/modules/$V && for m in $(cat modules.builtin); do [ -e "$m" ] || continue; mkdir -p "/root/stale-modules-$V/${m%/*}"; mv "$m" "/root/stale-modules-$V/$m"; echo "moved aside (now built in): ${m##*/}"; done; depmod -a $V'
fi
remote "set -e; [ -f /boot/test/Image ] || cp /boot/Image /boot/test/Image; sed -i 's/^default .*/default test/' $EXT; sync; ro >/dev/null 2>&1 || echo 'note: root still busy, staying rw until the reboot'"
echo "test slot updated; default boot entry: test"
[ -n "$REBOOT" ] && { remote 'systemctl reboot' || true; echo "rebooting $HOST (watch firmware-images/uart-logs/console.log)"; }
exit 0
