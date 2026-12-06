#!/bin/sh
# Shallow-clone TF-A, U-Boot and Linux at the tags pinned in versions.env, and
# check that each tag still resolves to the pinned commit.
. "$(dirname "$0")/common.sh"
fetch() { # name repo ref commit
	dir=$SRC/$1
	if [ -d "$dir/.git" ]; then
		have=$(git -C "$dir" rev-parse HEAD)
		if [ "$have" = "$4" ]; then log "$1 already at $3 ($4)"; check "$1" "$4"; return; fi
		log "$1: replacing $(git -C "$dir" describe --tags 2>/dev/null || echo "$have") with $3"; rm -rf "$dir"
	fi
	log "fetching $1 $3"
	git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$3" "$2" "$dir"
	check "$1" "$4"
	# TF-A pulls libfdt from a submodule, at the commit TF-A itself pins.
	if [ -f "$dir/.gitmodules" ] && [ "$1" = tfa ]; then
		git -C "$dir" submodule update --quiet --init --depth 1
	fi
}
check() { # name commit: the tag must still point where versions.env says
	got=$(git -C "$SRC/$1" rev-parse HEAD)
	[ "$got" = "$2" ] || { echo "$1: tag resolves to $got, but versions.env pins $2. Refusing to build."; exit 1; }
}
fetch tfa "$TFA_REPO" "$TFA_REF" "$TFA_COMMIT"
fetch u-boot "$UBOOT_REPO" "$UBOOT_REF" "$UBOOT_COMMIT"
fetch linux "$LINUX_REPO" "$LINUX_REF" "$LINUX_COMMIT"
for d in tfa u-boot linux; do
	printf '%-7s %s %s\n' "$d" "$(git -C "$SRC/$d" describe --tags)" "$(git -C "$SRC/$d" rev-parse HEAD)"
done | tee "$OUT/source-revisions.txt"
