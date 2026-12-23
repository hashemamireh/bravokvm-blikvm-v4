#!/bin/sh
# Build mainline Linux (Image, modules, board DTB) for the BliKVM v4.
. "$(dirname "$0")/common.sh"
L=$SRC/linux
B=$WORK/build/linux
mkdir -p "$B"
DTSDIR=$L/arch/arm64/boot/dts/allwinner
log "Linux $LINUX_REF: clean tree + patches/linux/*.patch"
# Start every build from the pristine pinned tree so the patch set is applied
# exactly once, in order. The build itself is out-of-tree (O=), so this only
# touches sources; make rebuilds just the files whose content changed.
git -C "$L" reset -q --hard
git -C "$L" clean -q -f -d
for p in "$REPO"/patches/linux/*.patch; do
	[ -e "$p" ] || continue
	git -C "$L" apply "$p" || { echo "FAILED: $(basename "$p")"; exit 1; }
	echo "applied: $(basename "$p")"
done
log "Linux $LINUX_REF: adding board DTS"
cp "$REPO/dts/sun50i-h616-blikvm-v4.dts" "$DTSDIR/"
grep -q 'sun50i-h616-blikvm-v4.dtb' "$DTSDIR/Makefile" \
	|| echo 'dtb-$(CONFIG_ARCH_SUNXI) += sun50i-h616-blikvm-v4.dtb' >> "$DTSDIR/Makefile"
log "config: arm64 defconfig + configs/linux/blikvm-v4.config"
make -C "$L" O="$B" CC="$KCC" defconfig >/dev/null
(cd "$L" && KCONFIG_CONFIG="$B/.config" scripts/kconfig/merge_config.sh -m -O "$B" \
	"$B/.config" "$REPO/configs/linux/blikvm-v4.config" >"$OUT/kconfig-merge.log" 2>&1)
make -C "$L" O="$B" CC="$KCC" olddefconfig >/dev/null
# Report fragment options that did not survive olddefconfig.
grep -E '^CONFIG_' "$REPO/configs/linux/blikvm-v4.config" | while IFS= read -r line; do
	grep -qxF "$line" "$B/.config" || echo "not applied: $line (now: $(grep -E "^(# )?${line%%=*}[= ]" "$B/.config" || echo unset))"
done | tee "$OUT/kconfig-not-applied.txt"
log "building Image, modules, dtbs (-j$JOBS)"
make -C "$L" O="$B" CC="$KCC" -j"$JOBS" Image modules allwinner/sun50i-h616-blikvm-v4.dtb W=1 \
	>"$OUT/linux-build.log" 2>&1 || { tail -40 "$OUT/linux-build.log"; exit 1; }
grep -E 'sun50i-h616-blikvm-v4' "$OUT/linux-build.log" | grep -iE 'warning|error' || echo "no warnings for the board DTS"
cp "$B/arch/arm64/boot/Image" "$OUT/Image"
cp "$B/arch/arm64/boot/dts/allwinner/sun50i-h616-blikvm-v4.dtb" "$OUT/"
cp "$B/.config" "$OUT/linux.config"
make -C "$L" O="$B" CC="$KCC" -s kernelrelease > "$OUT/kernelrelease"
ls -l "$OUT/Image" "$OUT/sun50i-h616-blikvm-v4.dtb"; cat "$OUT/kernelrelease"
# Which commit of the kernel's inputs this is; build-packages.sh refuses to
# package a kernel built from older ones.
git_count $LINUX_INPUTS > "$OUT/linux-inputs"
