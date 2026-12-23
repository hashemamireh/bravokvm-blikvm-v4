#!/bin/bash
# The whole build, in order, as CI runs it. Works in the build VM too.
#
#   ci-build.sh             the pinned build of rootfs/packages.lock; files
#                           the store lacks come from the lock's snapshot
#   ci-build.sh --refresh   with today's Arch Linux ARM and PiKVM packages;
#                           writes the new lock to rootfs/packages.lock, so
#                           the checkout must be writable (CI)
#
# Output in $WORK/out: the release image, the staged package repo (repo/),
# and logs. FREE_DISK=1 deletes the kernel tree once it is packaged.
set -euo pipefail
cd "$(dirname "$0")/.."
case $(uname -sm) in
	"Linux aarch64") ;;
	*) echo "This build needs arm64 Linux, and this is $(uname -sm). On a Mac, run it in the VM; on x86, let GitHub build it: see \"Build it yourself\" in README.md." >&2; exit 1 ;;
esac
REFRESH=
case ${1:-} in --refresh) REFRESH=1 ;; '') ;; *) echo "unknown option $1" >&2; exit 2 ;; esac
WORK=${WORK:-$HOME/blikvm-work}
step() { printf '\n######## %s\n' "$*"; }
step sources;        sh scripts/fetch-sources.sh
step u-boot;         sh scripts/build-uboot.sh
step kernel;         sh scripts/build-kernel.sh
if [ -n "$REFRESH" ]; then
	step "rootfs (refresh)"; bash scripts/build-rootfs.sh --refresh
	cp "$WORK/out/packages.lock" rootfs/packages.lock
else
	step snapshot;   bash scripts/snapshot.sh fetch
	step "rootfs (base)"; bash scripts/build-rootfs.sh
fi
step packages;       bash scripts/build-packages.sh
if [ -n "${FREE_DISK:-}" ]; then sudo rm -rf "$WORK/build/linux" "$WORK/src/linux"; df -h "$WORK" | tail -1; fi
step rootfs;         bash scripts/build-rootfs.sh
step image;          bash scripts/build-image.sh
step repo;           bash scripts/build-repo.sh
