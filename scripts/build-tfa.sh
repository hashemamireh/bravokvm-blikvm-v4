#!/bin/sh
# Build the TF-A BL31 (secure monitor) that U-Boot packs for the H616.
. "$(dirname "$0")/common.sh"
log "TF-A $TFA_REF: PLAT=sun50i_h616 bl31"
make -C "$SRC/tfa" -j"$JOBS" PLAT=sun50i_h616 DEBUG=0 bl31 >"$OUT/tfa-build.log" 2>&1 \
	|| { tail -30 "$OUT/tfa-build.log"; exit 1; }
cp "$SRC/tfa/build/sun50i_h616/release/bl31.bin" "$OUT/bl31.bin"
ls -l "$OUT/bl31.bin"
