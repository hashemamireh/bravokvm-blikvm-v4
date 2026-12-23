#!/bin/bash
# Collect the complete corresponding source for a published image, as the
# GPL and LGPL require of whoever distributes the binaries.
#
#   gather-sources.sh --plan   find the build recipe (PKGBUILD) for every
#                              package in rootfs/packages.lock at its exact
#                              version, and fetch our firmware sources. Small.
#   gather-sources.sh          also the complete source of every package
#                              (scripts/srcpkg.sh): recipe, upstream tarballs,
#                              git/hg trees at the pinned revision. Large.
#
# Output: $WORK/sources/ (publish it next to the image)
#   firmware/   this repo, Linux, U-Boot and TF-A at the pinned refs, configs
#   recipes/    one directory per package base, the PKGBUILD at that version
#   packages/   <pkgbase>-<version>.src.tar.xz (full mode)
#   plan.tsv    pkgbase, version, origin, recipe source, status
#
# Origins: PiKVM packages come from pikvm/packages (kvmd from pikvm/kvmd);
# Arch Linux ARM's own or modified recipes from archlinuxarm/PKGBUILDs;
# everything else from Arch's packaging repos at the version tag.
set -euo pipefail
if [ "$(id -u)" != 0 ]; then
	exec sudo WORK="${WORK:-$HOME/blikvm-work}" OWNER="$(id -u):$(id -g)" bash "$0" "$@"
fi
. "$(dirname "$0")/common.sh"
FULL=1
for a in "$@"; do
	case $a in
		--plan) FULL= ;;
		*) echo "unknown option $a" >&2; exit 2 ;;
	esac
done
LOCK=$REPO/rootfs/packages.lock
ROOT=$WORK/rootfs
DEST=$WORK/sources
GITC=$WORK/srcgit            # cached clones of the recipe repositories
mkdir -p "$DEST/firmware" "$DEST/recipes" "$DEST/packages" "$GITC"
GIT="git -c safe.directory=* -c advice.detachedHead=false"

log "firmware sources"
COMMIT=$($GIT -C "$REPO" rev-parse --short=12 HEAD)
$GIT -C "$REPO" diff --quiet HEAD || echo "WARNING: uncommitted changes in the repo are not in the archive"
$GIT -C "$REPO" archive --prefix="bravokvm-blikvm-v4-$COMMIT/" HEAD | xz -T0 > "$DEST/firmware/bravokvm-blikvm-v4-$COMMIT.tar.xz"
fw_archive() {   # name dir ref: tarball of a pinned tree, submodules included
	local name=$1 dir=$2 ref=$3 f="$DEST/firmware/$1-$3.tar.xz"
	[ -f "$f" ] && { echo "have $(basename "$f")"; return; }
	local t; t=$(mktemp -d)
	$GIT -C "$dir" archive --prefix="$name-$ref/" "$ref" | tar -C "$t" -x
	$GIT -C "$dir" submodule foreach --quiet 'echo $sm_path' 2>/dev/null | while read -r sm; do
		$GIT -C "$dir/$sm" archive --prefix="$name-$ref/$sm/" HEAD | tar -C "$t" -x
	done
	tar -C "$t" -c "$name-$ref" | xz -T0 > "$f"; rm -rf "$t"
	echo "wrote $(basename "$f")"
}
fw_archive linux "$SRC/linux" "$LINUX_REF"
fw_archive u-boot "$SRC/u-boot" "$UBOOT_REF"
fw_archive tf-a "$SRC/tfa" "$TFA_REF"
cp "$OUT/linux.config" "$DEST/firmware/linux-$LINUX_REF.config" 2>/dev/null || true
[ -f "$WORK/build/u-boot/.config" ] && cp "$WORK/build/u-boot/.config" "$DEST/firmware/u-boot-$UBOOT_REF.config" || true
cat > "$DEST/firmware/README" <<EOF
Firmware built by bravokvm-blikvm-v4 $COMMIT:
- linux-$LINUX_REF: Linux, plus patches/linux/*.patch and the board DTS from the
  bravokvm-blikvm-v4 archive; built config in linux-$LINUX_REF.config
- u-boot-$UBOOT_REF: U-Boot, configs/u-boot/blikvm_v4_defconfig
- tf-a-$TFA_REF: Trusted Firmware-A (BSD-3-Clause), PLAT=sun50i_h616
Build instructions: docs/development.md in the bravokvm-blikvm-v4 archive.
EOF

log "package recipes"
clone() {   # url dir: full clone, cached
	[ -d "$2/.git" ] && { $GIT -C "$2" fetch -q --tags origin 2>/dev/null || true; return; }
	$GIT clone -q "$1" "$2"
}
clone https://github.com/archlinuxarm/PKGBUILDs.git "$GITC/alarm-PKGBUILDs"
clone https://github.com/pikvm/packages.git "$GITC/pikvm-packages"
clone https://github.com/pikvm/kvmd.git "$GITC/pikvm-kvmd"

# PKGBUILD version without running it: pkgver, pkgrel, epoch assignments.
recipe_version() {   # PKGBUILD -> [epoch:]pkgver-pkgrel, or empty if not literal
	awk -F= '
		/^pkgver=/ { v=$2 } /^pkgrel=/ { r=$2 } /^epoch=/ { e=$2 }
		END { gsub(/["'"'"' ]/, "", v); gsub(/["'"'"' ]/, "", r); gsub(/["'"'"' ]/, "", e)
		      if (v == "" || v ~ /\$/ || r == "") exit; printf "%s%s-%s", (e != "" ? e ":" : ""), v, r }' "$1"
}
find_in_history() {   # repo path version -> commit whose path/PKGBUILD has that version
	local repo=$1 path=$2 want=$3 c
	for c in $($GIT -C "$repo" log --format=%H -- "$path/PKGBUILD" 2>/dev/null | head -400); do
		$GIT -C "$repo" show "$c:$path/PKGBUILD" > "$GITC/.pkgbuild" 2>/dev/null || continue
		[ "$(recipe_version "$GITC/.pkgbuild")" = "$want" ] && { echo "$c"; return 0; }
	done
	return 1
}
export_dir() {   # repo commit path dest
	rm -rf "$4"; mkdir -p "$4"
	$GIT -C "$1" archive "$2" "$3" | tar -C "$4" -x --strip-components="$(echo "$3" | awk -F/ '{print NF}')"
}

PLAN=$DEST/plan.tsv
printf 'pkgbase\tversion\torigin\trecipe\tstatus\n' > "$PLAN"
# Unique (pkgbase, version, packager) from the rootfs's package database.
for d in "$ROOT"/var/lib/pacman/local/*/; do
	awk '/^%NAME%/ { getline; n=$0 } /^%VERSION%/ { getline; v=$0 } /^%BASE%/ { getline; b=$0 }
	     /^%PACKAGER%/ { getline; p=$0 } END { print (b != "" ? b : n) "\t" v "\t" p }' "$d/desc"
done | sort -u > "$GITC/.bases"
echo "$(wc -l < "$GITC/.bases") package bases for $(grep -c '^pkg ' "$LOCK") packages"

while IFS=$'\t' read -r base ver packager; do
	out=$DEST/recipes/$base
	origin= recipe= status=missing
	if [[ $packager == *"Arch Linux ARM"* ]]; then
		for r in core extra alarm aur community; do
			[ -f "$GITC/alarm-PKGBUILDs/$r/$base/PKGBUILD" ] || continue
			origin=alarm
			if c=$(find_in_history "$GITC/alarm-PKGBUILDs" "$r/$base" "$ver"); then
				export_dir "$GITC/alarm-PKGBUILDs" "$c" "$r/$base" "$out"
				recipe="archlinuxarm/PKGBUILDs@${c:0:12}:$r/$base"; status=ok
			else
				recipe="archlinuxarm/PKGBUILDs:$r/$base"; status="version-not-found"
			fi
			break
		done
		if [ -z "$origin" ]; then
			origin=arch
			tag=${ver//:/-}
			# ALARM rebuilds of an Arch recipe may carry a ".N" pkgrel suffix.
			base_tag=$(echo "$tag" | sed -E 's/(-[0-9]+)\.[0-9]+$/\1/')
			url=https://gitlab.archlinux.org/archlinux/packaging/packages/$base.git
			if [ -f "$out/.blikvm-recipe" ] && grep -qE "@($tag|$base_tag)\$" "$out/.blikvm-recipe"; then
				recipe=$(cat "$out/.blikvm-recipe"); status=ok   # fetched by an earlier run
			else
				for t in "$tag" "$base_tag"; do
					# GitLab answers 429 when cloned too fast: back off and retry.
					for try in 1 2 3 4 5 6; do
						rm -rf "$out"
						err=$($GIT clone -q --depth 1 --branch "$t" "$url" "$out" 2>&1) && break
						case $err in *429*|*"Retry later"*) sleep $((try * 20)) ;; *) break ;; esac
					done
					if [ -f "$out/PKGBUILD" ]; then
						rm -rf "$out/.git"; recipe="archlinux/packaging/packages/$base@$t"; status=ok
						echo "$recipe" > "$out/.blikvm-recipe"; break
					fi
				done
				sleep 1
			fi
			[ $status = ok ] || recipe="archlinux/packaging/packages/$base (no tag $tag)"
		fi
	else
		origin=pikvm
		if [ "$base" = kvmd ]; then
			tag=v${ver%-*}
			if $GIT -C "$GITC/pikvm-kvmd" rev-parse -q --verify "refs/tags/$tag" >/dev/null; then
				rm -rf "$out"; mkdir -p "$out"
				$GIT -C "$GITC/pikvm-kvmd" archive "$tag" | tar -C "$out" -x
				recipe="pikvm/kvmd@$tag"; status=ok
			else
				recipe="pikvm/kvmd (no tag $tag)"
			fi
		elif [ -d "$GITC/pikvm-packages/packages/$base" ]; then
			if c=$(find_in_history "$GITC/pikvm-packages" "packages/$base" "$ver"); then
				export_dir "$GITC/pikvm-packages" "$c" "packages/$base" "$out"
				recipe="pikvm/packages@${c:0:12}:packages/$base"; status=ok
			else
				recipe="pikvm/packages:packages/$base"; status="version-not-found"
			fi
		else
			recipe="(not in pikvm/packages)"
		fi
	fi
	printf '%s\t%s\t%s\t%s\t%s\n' "$base" "$ver" "$origin" "$recipe" "$status" >> "$PLAN"
done < "$GITC/.bases"

echo "recipes: $(awk -F'\t' 'NR > 1 && $5 == "ok"' "$PLAN" | wc -l) found, $(awk -F'\t' 'NR > 1 && $5 != "ok"' "$PLAN" | wc -l) not found"
awk -F'\t' 'NR > 1 && $5 != "ok" { print "  " $1 " " $2 " (" $3 "): " $4 " " $5 }' "$PLAN"
awk -F'\t' 'NR > 1 { n[$3]++ } END { for (o in n) print "  origin " o ": " n[o] }' "$PLAN"

if [ -n "$FULL" ]; then
	log "full sources"
	# srcpkg.sh: makepkg --allsource, but version-control sources exported at
	# the pinned revision, without history. It runs in a throwaway Arch
	# chroot, as an unprivileged user.
	CH=$WORK/srcchroot
	if [ ! -x "$CH/usr/bin/hg" ]; then
		rm -rf "$CH"; cp -a "$ROOT" "$CH"
		mount --bind "$CH" "$CH"
		arch-chroot "$CH" /bin/bash -euo pipefail -c '
			pacman --noconfirm -Sy --needed git mercurial >/dev/null
			useradd -m srcbuild 2>/dev/null || true'
		umount "$CH"
	fi
	install -m755 "$REPO/scripts/srcpkg.sh" "$CH/usr/local/bin/srcpkg"
	mount --bind "$CH" "$CH"
	mkdir -p "$CH/work/recipes" "$CH/work/out" "$CH/work/tmp"
	mount --bind "$DEST/recipes" "$CH/work/recipes"
	mount --bind "$DEST/packages" "$CH/work/out"
	trap 'umount -R "$CH" 2>/dev/null || true' EXIT
	arch-chroot "$CH" chown -R srcbuild: /work/recipes /work/out /work/tmp
	awk -F'\t' 'NR > 1 && $5 == "ok" { print $1 "\t" $2 }' "$PLAN" | while IFS=$'\t' read -r base ver; do
		[ -f "$DEST/packages/$base-${ver//:/-}.src.tar.xz" ] && continue
		echo "== $base $ver"
		arch-chroot "$CH" runuser -u srcbuild -- srcpkg "$base" "$ver" /work/out \
			> "$DEST/packages/$base.log" 2>&1 </dev/null \
			&& rm -f "$DEST/packages/$base.log" || echo "   FAILED: see packages/$base.log"
	done
	umount -R "$CH"; trap - EXIT
	echo "source packages: $(ls "$DEST/packages"/*.src.tar.* 2>/dev/null | wc -l), failures: $(ls "$DEST/packages"/*.log 2>/dev/null | wc -l)"
fi
du -sh "$DEST"/* | sed "s|$DEST/||"
chown -R "$OWNER" "$DEST"
