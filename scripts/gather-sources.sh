#!/bin/bash
# Collect the complete corresponding source for a published image, as the
# GPL and LGPL require of whoever distributes the binaries.
#
#   gather-sources.sh --plan   find the build recipe (PKGBUILD) for every
#                              package in rootfs/packages.lock at its exact
#                              version. Small.
#   gather-sources.sh          also the complete source of every package
#                              (scripts/srcpkg.sh): recipe, upstream tarballs,
#                              git/hg trees at the pinned revision, and our
#                              firmware sources. Large.
#
# Output: $WORK/sources/ (the publish workflow attaches it to each release)
#   firmware/   this repo, Linux, U-Boot and TF-A at the pinned refs, configs
#   recipes/    one directory per package base, the PKGBUILD at that version
#   packages/   <pkgbase>-<version>.src.tar.xz (full mode)
#   plan.tsv    pkgbase, version, origin, recipe source, status
#
# What $WORK/sources already holds is kept, and what this lock does not need
# is deleted: start from the last release's sources, and only the difference
# is fetched. Exits 1 if anything is missing.
#
# Needs the lock's package files (snapshot.sh fetch gets them) and, in full
# mode, the config of the published kernel in $WORK/out/linux.config. On Arch
# Linux makepkg runs on the system itself, elsewhere in a chroot made from a
# built rootfs. SOURCE_COMMIT is the commit the image was built from, if not
# HEAD.
#
# Origins: PiKVM packages come from pikvm/packages (kvmd from pikvm/kvmd);
# Arch Linux ARM's own or modified recipes from archlinuxarm/PKGBUILDs;
# everything else from Arch's packaging repos at the version tag; ours from
# packages/ here.
set -euo pipefail
if [ "$(id -u)" != 0 ]; then
	exec sudo WORK="${WORK:-$HOME/blikvm-work}" OWNER="$(id -u):$(id -g)" bash "$0" "$@"
fi
OWNER=${OWNER:-0:0}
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
DL=$WORK/dl
STORE=$WORK/pkgcache
DEST=$WORK/sources
GITC=$WORK/srcgit            # cached clones of the recipe repositories
mkdir -p "$DEST/firmware" "$DEST/recipes" "$DEST/packages" "$GITC"
GIT="git -c safe.directory=* -c advice.detachedHead=false"
if [ -n "$FULL" ] && [ ! -f "$OUT/linux.config" ]; then
	echo "no $OUT/linux.config: the config the published kernel was built with"; exit 1
fi
# Packages whose source nobody needs from us.
#   linux-firmware: 650 MB of vendor binaries. We ship only Realtek's
#   (linux-firmware-realtek), under a licence that allows redistribution and
#   asks for no source.
NOT_NEEDED=" linux-firmware "
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

if [ -n "$FULL" ]; then
	log "firmware sources"
	F=$DEST/firmware
	COMMIT=$($GIT -C "$REPO" rev-parse --short=12 "${SOURCE_COMMIT:-HEAD}^{commit}")
	$GIT -C "$REPO" diff --quiet HEAD || echo "WARNING: uncommitted changes in the repo are not in the archive"
	for f in "$F"/*; do
		case ${f##*/} in "linux-$LINUX_REF.tar.xz"|"u-boot-$UBOOT_REF.tar.xz"|"tf-a-$TFA_REF.tar.xz") ;; *) rm -f "$f" ;; esac
	done
	$GIT -C "$REPO" archive --prefix="bravokvm-blikvm-v4-$COMMIT/" "$COMMIT" | xz -T0 > "$F/bravokvm-blikvm-v4-$COMMIT.tar.xz"
	fw_archive() {   # name dir ref: tarball of a pinned tree, submodules included
		local name=$1 dir=$2 ref=$3 f="$F/$1-$3.tar.xz"
		[ -f "$f" ] && { echo "have $(basename "$f")"; return; }
		local t; t=$(mktemp -d "$WORK/fw.XXXXXX")
		$GIT -C "$dir" archive --prefix="$name-$ref/" "$ref" | tar -C "$t" -x
		$GIT -C "$dir" submodule foreach --quiet 'echo $sm_path' 2>/dev/null | while read -r sm; do
			$GIT -C "$dir/$sm" archive --prefix="$name-$ref/$sm/" HEAD | tar -C "$t" -x
		done
		tar -C "$t" -c "$name-$ref" | xz -T0 > "$f.part"; mv "$f.part" "$f"; rm -rf "$t"
		echo "wrote $(basename "$f")"
	}
	if [ ! -f "$F/linux-$LINUX_REF.tar.xz" ] || [ ! -f "$F/u-boot-$UBOOT_REF.tar.xz" ] || [ ! -f "$F/tf-a-$TFA_REF.tar.xz" ]; then
		# It checks that the tags still are the pinned commits.
		GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0='*' sh "$REPO/scripts/fetch-sources.sh"
	fi
	fw_archive linux "$SRC/linux" "$LINUX_REF"
	fw_archive u-boot "$SRC/u-boot" "$UBOOT_REF"
	fw_archive tf-a "$SRC/tfa" "$TFA_REF"
	cp "$OUT/linux.config" "$F/linux-$LINUX_REF.config"
	cat > "$F/README" <<EOF
Firmware built by bravokvm-blikvm-v4 $COMMIT:
- linux-$LINUX_REF: Linux, plus patches/linux/*.patch and the board DTS from the
  bravokvm-blikvm-v4 archive; built config in linux-$LINUX_REF.config
- u-boot-$UBOOT_REF: U-Boot, configs/u-boot/blikvm_v4_defconfig
- tf-a-$TFA_REF: Trusted Firmware-A (BSD-3-Clause), PLAT=sun50i_h616
Build instructions: docs/development.md in the bravokvm-blikvm-v4 archive.
EOF
fi

log "package recipes"
clone() {   # url dir: full clone, cached and brought up to date
	[ -d "$2/.git" ] || { $GIT clone -q "$1" "$2"; return; }
	$GIT -C "$2" fetch -q --tags origin
	$GIT -C "$2" reset -q --hard origin/HEAD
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
# Unique (pkgbase, version, packager) of the lock's packages: from each
# package's own metadata, and for those that came with the Arch Linux ARM
# tarball from its package database.
tar -xzf "$DL/$(awk '$1 == "tarball" { print $2 }' "$LOCK")" -C "$T" --wildcards './var/lib/pacman/local/*/desc'
while read -r _ name ver file _; do
	[ ! -d "$REPO/packages/$name" ] || continue   # ours replaces it (ustreamer)
	if [ "$file" = - ]; then
		awk '/^%NAME%/ { getline; n=$0 } /^%VERSION%/ { getline; v=$0 } /^%BASE%/ { getline; b=$0 }
		     /^%PACKAGER%/ { getline; p=$0 } END { print (b != "" ? b : n) "\t" v "\t" p }' \
			"$T/var/lib/pacman/local/$name-$ver/desc"
	else
		tar -xOf "$STORE/$file" --occurrence=1 .PKGINFO \
			| awk -F' = ' '$1 == "pkgname" { n=$2 } $1 == "pkgbase" { b=$2 } $1 == "pkgver" { v=$2 }
			     $1 == "packager" { p=$2 } END { print (b != "" ? b : n) "\t" v "\t" p }'
	fi
done < <(grep '^pkg ' "$LOCK") > "$T/bases"
sort -u "$T/bases" > "$GITC/.bases"
# Ours, where the recipe fetches anything; the others are all in this repo.
for d in "$REPO"/packages/*/; do
	name=$(basename "$d")
	sed -n '/^source=/,/)/p' "$d/PKGBUILD" | grep -qE 'https?://' || continue
	printf '%s\t%s\t%s\n' "$name" "$(pkg_version "$name")" bravokvm >> "$GITC/.bases"
done
echo "$(wc -l < "$GITC/.bases") package bases for $(grep -c '^pkg ' "$LOCK") packages"

while IFS=$'\t' read -r base ver packager; do
	out=$DEST/recipes/$base
	origin= recipe= status=missing
	if [[ $NOT_NEEDED == *" $base "* ]]; then
		printf '%s\t%s\t-\t-\t%s\n' "$base" "$ver" "not needed" >> "$PLAN"; continue
	fi
	if [ "$packager" = bravokvm ]; then
		origin=bravokvm
		rm -rf "$out"; mkdir -p "$out"
		find "$REPO/packages/$base" -maxdepth 1 -type f -exec cp {} "$out/" \;
		recipe="bravokvm-blikvm-v4:packages/$base"; status=ok
	elif [[ $packager == *"Arch Linux ARM"* ]]; then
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

echo "recipes: $(awk -F'\t' 'NR > 1 && $5 == "ok"' "$PLAN" | wc -l) found"
MISSING=$(awk -F'\t' 'NR > 1 && $5 != "ok" && $5 != "not needed" { print "  " $1 " " $2 " (" $3 "): " $4 " " $5 }' "$PLAN")
awk -F'\t' 'NR > 1 { n[$3]++ } END { for (o in n) print "  origin " o ": " n[o] }' "$PLAN"

# Drop what an earlier lock needed.
awk -F'\t' 'NR > 1 && $5 == "ok" { v = $2; gsub(/:/, "-", v); print $1 "\t" $1 "-" v }' "$PLAN" > "$T/keep"
cut -f1 "$T/keep" > "$T/keep-recipes"; cut -f2 "$T/keep" > "$T/keep-packages"
for d in "$DEST"/recipes/*/; do
	if ! grep -qxF "$(basename "$d")" "$T/keep-recipes"; then rm -rf "$d"; fi
done
for f in "$DEST"/packages/*; do
	n=${f##*/}
	case $n in
		CHECKSUM-NOTES.txt|'*') ;;
		*.src.tar.xz) if ! grep -qxF "${n%.src.tar.xz}" "$T/keep-packages"; then rm -f "$f"; echo "dropped $n"; fi ;;
		*) rm -f "$f" ;;
	esac
done
if [ -f "$DEST/packages/CHECKSUM-NOTES.txt" ]; then
	awk 'NR == FNR { keep[$1] = 1; next } ($1 in keep) && !seen[$0]++' \
		"$T/keep-packages" "$DEST/packages/CHECKSUM-NOTES.txt" > "$T/notes"
	cp "$T/notes" "$DEST/packages/CHECKSUM-NOTES.txt"
fi

if [ -n "$FULL" ]; then
	log "full sources"
	# srcpkg.sh: makepkg --allsource, but version-control sources exported at
	# the pinned revision, without history. It runs as an unprivileged user.
	if command -v makepkg >/dev/null; then
		id srcbuild >/dev/null 2>&1 || useradd -m srcbuild
		B=$(mktemp -d "$WORK/srcbuild.XXXXXX"); mkdir "$B/tmp"; cp "$REPO/scripts/srcpkg.sh" "$B/"
		chown -R srcbuild: "$B" "$DEST/recipes" "$DEST/packages"
		trap 'rm -rf "$T" "$B"' EXIT
		srcpkg() {
			runuser -u srcbuild -- env HOME=/home/srcbuild RECIPES="$DEST/recipes" TMP="$B/tmp" \
				bash "$B/srcpkg.sh" "$1" "$2" "$DEST/packages"
		}
	else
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
		trap 'umount -R "$CH" 2>/dev/null || true; rm -rf "$T"' EXIT
		arch-chroot "$CH" chown -R srcbuild: /work/recipes /work/out /work/tmp
		srcpkg() { arch-chroot "$CH" runuser -u srcbuild -- srcpkg "$1" "$2" /work/out; }
	fi
	# Upstream servers have bad moments: go round again for what failed.
	for try in 1 2 3; do
		failed=
		while IFS=$'\t' read -r base ver; do
			[ -f "$DEST/packages/$base-${ver//:/-}.src.tar.xz" ] && continue
			echo "== $base $ver"
			if srcpkg "$base" "$ver" > "$T/log" 2>&1 </dev/null; then
				rm -f "$DEST/packages/$base.log"
			else
				cp "$T/log" "$DEST/packages/$base.log"
				failed="$failed $base"
				echo "   FAILED (try $try of 3): $(grep -iE 'error|fatal' "$T/log" | tail -1)"
			fi
		done < <(awk -F'\t' 'NR > 1 && $5 == "ok" { print $1 "\t" $2 }' "$PLAN")
		[ -n "$failed" ] || break
		[ "$try" = 3 ] || sleep "${RETRY_WAIT:-120}"
	done
	for base in $failed; do
		MISSING+=${MISSING:+$'\n'}"  $base: could not fetch its source (packages/$base.log)"
		echo "---- $base:"; tail -15 "$DEST/packages/$base.log"
	done
	echo "source packages: $(find "$DEST/packages" -name '*.src.tar.xz' | wc -l)"
	if [ -d "${CH:-}" ]; then umount -R "$CH"; fi
fi
du -sh "$DEST"/* | sed "s|$DEST/||"
chown -R "$OWNER" "$DEST"
[ -z "$MISSING" ] || { echo "MISSING:"; echo "$MISSING"; exit 1; }
echo "complete"
