# Shared settings for the build scripts. Run them inside the Linux build VM.
set -eu
REPO=$(cd "$(dirname "$0")/.." && pwd)
. "$REPO/scripts/versions.env"
# Sources and build trees live on the VM's own (case-sensitive) disk,
# never in the synced project folder.
WORK=${WORK:-$HOME/blikvm-work}
SRC=$WORK/src
OUT=$WORK/out
JOBS=${JOBS:-$(nproc 2>/dev/null || echo 1)}
mkdir -p "$SRC" "$OUT"
log() { printf '\n==> %s\n' "$*"; }
# The C compiler for the kernel and U-Boot: through ccache when CCACHE_DIR is
# set and ccache is installed (CI keeps that directory between runs). Every
# make of a tree must use the same CC, or kbuild rebuilds it all.
KCC=gcc
if [ -n "${CCACHE_DIR:-}" ] && command -v ccache >/dev/null 2>&1; then KCC="ccache gcc"; fi

# The commits that changed these paths, a number that only grows on main.
git_count() { git -c safe.directory='*' -C "$REPO" rev-list --count HEAD -- "$@"; }
# What the kernel is built from; build-kernel.sh records their commit count.
LINUX_INPUTS="patches/linux configs/linux dts scripts/build-kernel.sh"
# The version (pkgver-pkgrel) packages/<name> builds at. The kernel's: its
# release without dashes (7.4.0-rc5 -> 7.4.0rc5, which sorts before 7.4.0),
# and the commits that changed it. The platform's: the commits that changed
# it. The others': their PKGBUILD.
pkg_version() {
	case $1 in
		linux-blikvm-v4)
			[ -f "$OUT/kernelrelease" ] || return 1
			echo "$(sed 's/-dirty$//; s/-//g' "$OUT/kernelrelease")-$(git_count $LINUX_INPUTS packages/linux-blikvm-v4)" ;;
		kvmd-platform-blikvm-v4) echo "$(git_count packages/kvmd-platform-blikvm-v4 scripts/rebrand.py branding/web)-1" ;;
		bravokvm-keyring) echo "$(git_count keys packages/bravokvm-keyring)-1" ;;
		*) (cd "$REPO/packages/$1" && bash -c 'source ./PKGBUILD >/dev/null 2>&1; echo "$pkgver-$pkgrel"') ;;
	esac
}
# A file's name as a GitHub release asset. GitHub renames names with
# characters such as ':' (package epochs) and '+', so we rename them first,
# the same way everywhere: snapshot, downloads, and the package repo.
asset_name() { printf '%s\n' "$1" | sed 's/[^A-Za-z0-9._-]/_/g'; }
