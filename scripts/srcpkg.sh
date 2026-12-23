#!/bin/bash
# One package's complete source, for gather-sources.sh. Runs on Arch
# Linux (or in the source chroot) as an unprivileged user:
#
#   srcpkg.sh <pkgbase> <version> <outdir>
#
# Like `makepkg --allsource`, except that git and Mercurial sources are
# exported as plain trees at the pinned revision instead of whole repositories
# with their history. Git submodules are filled in at the commit the parent
# repository pins. Everything else (tarballs, patches, the PKGBUILD and its
# local files) is copied as makepkg downloaded and checksum-verified it.
#
# Output: <outdir>/<pkgbase>-<version>.src.tar.xz (":" in the version as "-"),
# with SOURCES.txt listing each version-control source, its URL and the exact
# revision exported.
#
# RECIPES: the directory with the recipes; TMP: one for temporary files. The
# defaults are where gather-sources.sh's chroot has them.
set -eo pipefail   # not -u: makepkg's helpers rely on unset variables
base=$1 ver=$2 out=$3
CARCH=aarch64
. /usr/share/makepkg/util/source.sh   # get_protocol, get_filename, ...
work=${TMP:-/work/tmp}/$base
recipe=$work/recipe   # a copy: makepkg and we may change it
name=$base-${ver//:/-}
stage=$work/stage/$name
rm -rf "$work"; mkdir -p "$work/srcdest" "$stage"
cp -a "${RECIPES:-/work/recipes}/$base" "$recipe"
export SRCDEST=$work/srcdest GIT_TERMINAL_PROMPT=0
G="git -c advice.detachedHead=false -c init.defaultBranch=main"
cd "$recipe"
# Git servers that are often down, for packages whose recipe also lists the
# project's own release tarball of the same version: while the server does
# not answer, that tarball is the source. makepkg gets a recipe without the
# git source; the one we publish stays as it is.
declare -A TARBALL_WILL_DO=([gdbm]=https://git.gnu.org.ua/gdbm.git)
NOTE=
if [ -n "${TARBALL_WILL_DO[$base]:-}" ] && ! timeout 60 $G ls-remote "${TARBALL_WILL_DO[$base]}" >/dev/null 2>&1; then
	NOTE="${TARBALL_WILL_DO[$base]} did not answer: the source here is the project's release tarball of the same version."
	echo "$NOTE"
	cp PKGBUILD "$work/PKGBUILD"
	cat >> PKGBUILD <<-END
		for i in "\${!source[@]}"; do
			if [[ \${source[i]} == *"${TARBALL_WILL_DO[$base]}"* ]]; then
				unset "source[i]" "sha256sums[i]" "sha512sums[i]" "b2sums[i]"
			fi
		done
		source=("\${source[@]}")
		[ -z "\${sha256sums+x}\${sha256sums[*]}" ] || sha256sums=("\${sha256sums[@]}")
		[ -z "\${sha512sums+x}\${sha512sums[*]}" ] || sha512sums=("\${sha512sums[@]}")
		[ -z "\${b2sums+x}\${b2sums[*]}" ] || b2sums=("\${b2sums[@]}")
	END
fi
mapfile -t SRC < <(set +e; source ./PKGBUILD >/dev/null 2>&1; printf '%s\n' "${source[@]}" "${source_aarch64[@]}" | grep .)

url_of() { local u; u=$(get_url "$1"); u=${u#*+}; u=${u%%#*}; printf '%s\n' "${u%%\?*}"; }
norm() { local u=${1,,}; u=${u#*://}; u=${u%/}; printf '%s\n' "${u%.git}"; }

fetch_rev() {   # repo name: fetch just that revision. makepkg accepts a tag,
	# branch or commit name in any of #tag=, #commit=, #branch=, so try each.
	local d=$1 r=$2
	if [[ $r =~ ^[0-9a-f]{40}$ ]]; then
		$G -C "$d" fetch -q --depth 1 origin "$r" 2>/dev/null && return
	else
		$G -C "$d" fetch -q --depth 1 origin "refs/tags/$r:refs/tags/$r" 2>/dev/null && return
		$G -C "$d" fetch -q --depth 1 origin "refs/heads/$r:refs/heads/$r" 2>/dev/null && return
	fi
	# No shallow fetch (a "dumb" HTTP server, or a host that won't serve a
	# commit by id): fetch everything. Only the download grows, not the output.
	$G -C "$d" fetch -q origin '+refs/heads/*:refs/heads/*' '+refs/tags/*:refs/tags/*'
}

# Git servers that are often down, and a mirror with the same repositories,
# used when the server does not deliver. makepkg checks the recipe's checksum
# either way, and from a mirror nothing else is accepted (step 2).
declare -A GIT_MIRROR=([https://git.netfilter.org]=https://repo.or.cz) MIRRORED=()
fetch_source() {   # name rev url
	local d=$SRCDEST/$1 rev=$2 url=$3 m=${GIT_MIRROR[${3%/*}]:-}
	if [ -z "$m" ]; then fetch_rev "$d" "$rev"; return; fi
	(G="timeout 60 $G"; $G -C "$d" ls-remote origin >/dev/null && fetch_rev "$d" "$rev") && return
	m=$m/$(basename "$url" .git).git
	echo "$url did not deliver: using $m"
	MIRRORED[$1]=$m
	local G="$G -c url.$m.insteadOf=$url"
	fetch_rev "$d" "$rev"
}

# 1. Git sources become empty repositories that know their origin; the pinned
#    ones get just the pinned commit. makepkg --holdver then leaves them alone.
declare -A SUBURL=() SUBSRC=()   # unpinned git sources (submodules): name -> normalised url, entry
for s in "${SRC[@]}"; do
	[ "$(get_protocol "$s")" = git ] || continue
	f=$(get_filename "$s"); d=$SRCDEST/$f; frag=$(get_uri_fragment "$s")
	$G init -q --bare "$d"; $G -C "$d" remote add origin "$(url_of "$s")"
	case ${frag%%=*} in
		tag|commit|branch) fetch_source "$f" "${frag#*=}" "$(url_of "$s")" ;;
		*) SUBURL[$f]=$(norm "$(url_of "$s")"); SUBSRC[$f]=$s ;;
	esac
done

# Upstream hosts that are often down (a directory, as a pattern), and an
# official mirror of the same files. makepkg still verifies the checksum,
# whichever one served it. GNU names signatures .sig, some projects .asc.
declare -A MIRROR=(
	["https://gmplib.org/download/gmp"]=https://ftpmirror.gnu.org/gnu/gmp
	["https://www.nano-editor.org/dist/v*"]=https://ftpmirror.gnu.org/gnu/nano
)
for s in "${SRC[@]}"; do
	u=$(get_url "$s"); m=
	# shellcheck disable=SC2053 # a pattern
	for k in "${!MIRROR[@]}"; do [[ ${u%/*} != $k ]] || m=${MIRROR[$k]}; done
	[ -n "$m" ] || continue
	f=$(get_filename "$s"); n=${u##*/}
	curl -fsSL --connect-timeout 20 --max-time 120 -o "$SRCDEST/$f" "$u" 2>/dev/null \
		|| curl -fsSL --max-time 300 -o "$SRCDEST/$f" "$m/$n" \
		|| curl -fsSL --max-time 300 -o "$SRCDEST/$f" "$m/${n%.asc}.sig" || rm -f "$SRCDEST/$f"
done

# 2. makepkg downloads the rest and verifies every checksum, the git ones too
#    (Arch's git checksums hash `git archive` of the pinned revision).
# --ignorearch: Arch's recipes say x86_64; Arch Linux ARM builds them as they are.
declare -A BADSUM=()
if ! makepkg --verifysource --ignorearch --holdver --skippgpcheck --nodeps --noconfirm 2>&1 | tee "$work/makepkg.log"; then
	# A version-control checksum hashes the archive of the pinned revision.
	# It can fail without the download being wrong: Mercurial's archive
	# format differs between versions, and upstream may have moved a tag
	# since the recipe was written. Accept that for VCS sources only, every
	# other file must have passed; the exact revision exported is recorded,
	# and the mismatch is reported in SOURCES.txt and $out/CHECKSUM-NOTES.txt.
	failed=$(sed -nE 's/^ +(.+) \.\.\. FAILED$/\1/p' "$work/makepkg.log")
	[ -n "$failed" ] && [ "$(grep -c 'ERROR' "$work/makepkg.log")" = 1 ] \
		&& grep -q 'did not pass the validity check' "$work/makepkg.log" || exit 1
	for f in $failed; do
		[ -z "${MIRRORED[$f]:-}" ] || { echo "ERROR: $f from ${MIRRORED[$f]} is not what the recipe expects"; exit 1; }
		for s in "${SRC[@]}"; do
			[ "$(get_filename "$s")" = "$f" ] || continue
			case $(get_protocol "$s") in
				hg) BADSUM[$f]="checksum differs from the PKGBUILD's (Mercurial archive format varies by hg version)"; continue 2 ;;
				git) BADSUM[$f]="CHECKSUM DIFFERS from the PKGBUILD's: upstream moved the tag since the recipe was written, or the recipe is wrong"; continue 2 ;;
			esac
		done
		exit 1
	done
fi

# 3. The source tree: the recipe directory, every downloaded file, VCS exports.
cp -a "$recipe/." "$stage/"
[ ! -f "$work/PKGBUILD" ] || cp "$work/PKGBUILD" "$stage/PKGBUILD"
rm -rf "$stage/src" "$stage/pkg" "$stage/.blikvm-recipe"
manifest=$stage/SOURCES.txt
{
	echo "Complete source of $base $ver, as built for bravokvm-blikvm-v4."
	echo "PKGBUILD and the files beside it are the build recipe. Version-control"
	echo "sources are plain trees of the revision below, without history; to"
	echo "rebuild with makepkg, point each source entry at its directory."
	echo
	[ -z "$NOTE" ] || echo "$NOTE"
} > "$manifest"
git_export() {   # repo commit dest: tree at commit, submodules from the sources
	local repo=$1 rev=$2 dest=$3 mode type sha path key url sub found
	mkdir -p "$dest"
	$G -C "$repo" archive "$rev" | tar -C "$dest" -x
	$G -C "$repo" ls-tree -r "$rev" | while read -r mode type sha path; do
		[ "$type" = commit ] || continue
		key=$($G -C "$repo" config --blob "$rev:.gitmodules" --get-regexp '^submodule\..*\.path$' \
			| awk -v p="$path" '$2 == p { sub(/^submodule\./, "", $1); sub(/\.path$/, "", $1); print $1; exit }')
		url=$($G -C "$repo" config --blob "$rev:.gitmodules" --get "submodule.$key.url" 2>/dev/null || true)
		found=
		for sub in "${!SUBURL[@]}"; do
			[ "${SUBURL[$sub]}" = "$(norm "$url")" ] && { found=$sub; break; }
		done
		if [ -z "$found" ]; then
			echo "  $path: submodule $url @ $sha (not a source of this package, not used by its build)" >> "$manifest"
			continue
		fi
		$G -C "$SRCDEST/$found" cat-file -e "$sha^{commit}" 2>/dev/null \
			|| $G -C "$SRCDEST/$found" fetch -q --depth 1 origin "$sha" </dev/null \
			|| $G -C "$SRCDEST/$found" fetch -q origin </dev/null   # host refuses fetch by commit
		echo "  $path: submodule $url @ $sha" >> "$manifest"
		echo "$found" >> "$work/used"
		rmdir "$dest/$path" 2>/dev/null || true
		git_export "$SRCDEST/$found" "$sha" "$dest/$path" </dev/null
	done
}
for s in "${SRC[@]}"; do
	f=$(get_filename "$s"); frag=$(get_uri_fragment "$s")
	case $(get_protocol "$s") in
		local) ;;   # already in the recipe directory
		git)
			[ -n "${SUBURL[$f]:-}" ] && continue   # exported inside its parent below
			sha=$($G -C "$SRCDEST/$f" rev-parse "${frag#*=}^{commit}")
			echo "$f/: $(url_of "$s") ${frag:+($frag) }@ $sha${MIRRORED[$f]:+, fetched from ${MIRRORED[$f]}}${BADSUM[$f]:+ - ${BADSUM[$f]}}" >> "$manifest"
			[ -z "${BADSUM[$f]:-}" ] || echo "$name $f@$sha: ${BADSUM[$f]}" >> "$out/CHECKSUM-NOTES.txt"
			git_export "$SRCDEST/$f" "$sha" "$stage/$f"
			;;
		hg)
			rev=${frag#*=}; [ -n "$frag" ] || rev=default
			id=$(hg -R "$SRCDEST/$f" log -r "$rev" -T '{node}')
			echo "$f/: $(url_of "$s") ${frag:+($frag) }@ $id${BADSUM[$f]:+ - ${BADSUM[$f]}}" >> "$manifest"
			[ -z "${BADSUM[$f]:-}" ] || echo "$name $f@$id: ${BADSUM[$f]}" >> "$out/CHECKSUM-NOTES.txt"
			hg --config ui.archivemeta=false -R "$SRCDEST/$f" archive -r "$id" "$stage/$f"
			;;
		*) cp -L "$SRCDEST/$f" "$stage/" ;;
	esac
done
# Submodule sources that no parent pins (unusual): their default branch tip.
for f in "${!SUBURL[@]}"; do
	grep -qx "$f" "$work/used" 2>/dev/null && continue
	$G -C "$SRCDEST/$f" fetch -q --depth 1 origin HEAD
	sha=$($G -C "$SRCDEST/$f" rev-parse FETCH_HEAD)
	echo "$f/: $(url_of "${SUBSRC[$f]}") @ $sha (not pinned by the PKGBUILD)" >> "$manifest"
	git_export "$SRCDEST/$f" "$sha" "$stage/$f"
done

tar -C "$work/stage" --sort=name --owner=0 --group=0 --numeric-owner -c "$name" \
	| xz -T0 -6 > "$out/$name.src.tar.xz.part"
mv "$out/$name.src.tar.xz.part" "$out/$name.src.tar.xz"
rm -rf "$work"
