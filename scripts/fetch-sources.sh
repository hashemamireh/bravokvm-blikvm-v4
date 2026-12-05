#!/bin/sh
# Shallow-clone TF-A, U-Boot and Linux at the refs pinned in versions.env.
. "$(dirname "$0")/common.sh"
fetch() { # name repo ref
	dir=$SRC/$1
	if [ -d "$dir/.git" ]; then
		have=$(git -C "$dir" describe --tags --exact-match 2>/dev/null || true)
		if [ "$have" = "$3" ]; then log "$1 already at $3"; return; fi
		log "$1: replacing $have with $3"; rm -rf "$dir"
	fi
	log "fetching $1 $3"
	git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$3" "$2" "$dir"
	# TF-A pulls libfdt from a submodule.
	if [ -f "$dir/.gitmodules" ] && [ "$1" = tfa ]; then
		git -C "$dir" submodule update --quiet --init --depth 1
	fi
}
fetch tfa "$TFA_REPO" "$TFA_REF"
fetch u-boot "$UBOOT_REPO" "$UBOOT_REF"
fetch linux "$LINUX_REPO" "$LINUX_REF"
for d in tfa u-boot linux; do
	printf '%-7s %s %s\n' "$d" "$(git -C "$SRC/$d" describe --tags)" "$(git -C "$SRC/$d" rev-parse HEAD)"
done | tee "$OUT/source-revisions.txt"
