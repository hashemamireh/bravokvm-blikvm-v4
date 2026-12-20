#!/bin/sh
# Build mainline U-Boot (SPL + U-Boot + BL31) for the BliKVM v4.
# Output: $OUT/u-boot-sunxi-with-spl.bin, written to the card at 8 KiB.
. "$(dirname "$0")/common.sh"
U=$SRC/u-boot
[ -f "$OUT/bl31.bin" ] || "$REPO/scripts/build-tfa.sh"
log "U-Boot $UBOOT_REF: clean tree, DT patches, board DTS and defconfig"
git -C "$U" reset -q --hard
git -C "$U" clean -q -f -d
# The board DTS relies on SoC dtsi nodes our kernel patches add (e.g. the
# H616 PWM controller). U-Boot builds DTs from dts/upstream, so apply the
# kernel patches that touch only arch/arm64/boot/dts there as well.
for p in "$REPO"/patches/linux/*.patch; do
	files=$(grep -E '^\+\+\+ b/' "$p" | sed 's|^+++ b/||')
	[ -n "$files" ] || continue
	if ! echo "$files" | grep -qv '^arch/arm64/boot/dts/'; then
		git -C "$U" apply -p5 --directory=dts/upstream/src/arm64 "$p"
		echo "dts patch: $(basename "$p")"
	fi
done
cp "$REPO/dts/sun50i-h616-blikvm-v4.dts" "$U/dts/upstream/src/arm64/allwinner/"
cp "$REPO/configs/u-boot/blikvm_v4_defconfig" "$U/configs/"
make -C "$U" CC="$KCC" blikvm_v4_defconfig >/dev/null
make -C "$U" CC="$KCC" -j"$JOBS" BL31="$OUT/bl31.bin" SCP=/dev/null >"$OUT/u-boot-build.log" 2>&1 \
	|| { tail -40 "$OUT/u-boot-build.log"; exit 1; }
grep -iE 'warning' "$OUT/u-boot-build.log" | grep -v 'SCP firmware' | head -20 || true
cp "$U/u-boot-sunxi-with-spl.bin" "$OUT/"
# Report defconfig options Kconfig silently dropped.
grep -E '^CONFIG_' "$REPO/configs/u-boot/blikvm_v4_defconfig" | while IFS= read -r line; do
	grep -qxF "$line" "$U/.config" || echo "not applied: $line"
done | tee "$OUT/u-boot-config-not-applied.txt"
ls -l "$OUT/u-boot-sunxi-with-spl.bin"
