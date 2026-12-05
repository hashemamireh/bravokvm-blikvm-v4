#!/bin/sh
# Compile the board device tree against a Linux source tree and report warnings.
# Usage: scripts/check-dts.sh <linux-src> [out.dtb]
# <linux-src> needs arch/arm64/boot/dts/allwinner/ and include/dt-bindings/
# (a full kernel checkout works).
set -eu
LINUX=${1:?usage: $0 <linux-src> [out.dtb]}
HERE=$(cd "$(dirname "$0")/.." && pwd)
OUT=${2:-$HERE/build/sun50i-h616-blikvm-v4.dtb}
mkdir -p "$(dirname "$OUT")"
DTSDIR="$LINUX/arch/arm64/boot/dts/allwinner"
[ -d "$DTSDIR" ] || DTSDIR="$LINUX/dts"   # trimmed mirror layout
${CPP:-cc -E} -nostdinc -undef -D__DTS__ -x assembler-with-cpp -P \
    -I "$DTSDIR" -I "$LINUX/include" \
    "$HERE/dts/sun50i-h616-blikvm-v4.dts" > "$OUT.pre.dts"
dtc -I dts -O dtb -@ -Wno-unique_unit_address -o "$OUT" "$OUT.pre.dts"
echo "OK: $OUT ($(wc -c < "$OUT") bytes)"
