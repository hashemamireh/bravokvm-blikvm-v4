#!/bin/bash
# Is there a release newer than the one we build? Releases only, never -rc
# tags, of one of the sources we build ourselves: the firmware
# (scripts/versions.env) and PiKVM's ustreamer, which we patch
# (packages/ustreamer/PKGBUILD).
#
#   upstream-updates.sh linux | u-boot | tf-a | ustreamer
#
# Prints an issue title, then its body (Markdown); exits 1 if nothing is
# newer. Two kinds of newer release:
#   - our line: the release of the -rc we build (v7.4 for v7.4-rc5), or a
#     point release (v7.4.3, v2027.01.1, v2.16.1). Routine to take.
#   - a later line (v7.5, v2027.04, v2.17.0, ustreamer v6.68): a port.
set -euo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd)
. "$REPO/scripts/versions.env"
case ${1:-} in
linux)
	NAME=Linux REF=$LINUX_REF VAR=LINUX
	# The stable tree has every mainline tag and the point releases.
	URL=https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git
	major=$(echo "${REF#v}" | cut -d. -f1)
	PATTERNS="v$major.* v$((major + 1)).*"
	HOW="set \`LINUX_REF\` and \`LINUX_COMMIT\` (point releases: set \`LINUX_REPO\` to $URL), then follow \"Kernel\" in \`docs/update-runbook.md\`: build, test slot, smoke test, then the testing branch. Devices get it as an update." ;;
u-boot)
	NAME=U-Boot REF=$UBOOT_REF VAR=UBOOT URL=$UBOOT_REPO PATTERNS="v20*"
	HOW="set \`UBOOT_REF\` and \`UBOOT_COMMIT\`, then follow \"U-Boot and Trusted Firmware-A\" in \`docs/update-runbook.md\`. U-Boot is not a package: devices get it only with a new image." ;;
tf-a)
	NAME=TF-A REF=$TFA_REF VAR=TFA URL=$TFA_REPO PATTERNS="v*"
	HOW="set \`TFA_REF\` and \`TFA_COMMIT\`, then follow \"U-Boot and Trusted Firmware-A\" in \`docs/update-runbook.md\`. TF-A goes into the U-Boot image: devices get it only with a new image." ;;
ustreamer)
	NAME=ustreamer VAR=USTREAMER URL=https://github.com/pikvm/ustreamer.git PATTERNS="v*"
	REF=v$(sed -n 's/^pkgver=//p' "$REPO/packages/ustreamer/PKGBUILD")
	LATER="PiKVM's newer release: rebuild ours on it"
	HOW="rebase our patches (\`packages/ustreamer/*.patch\`) onto the new release, take PiKVM's recipe changes from [pikvm/packages](https://github.com/pikvm/packages/tree/master/packages/ustreamer) into \`packages/ustreamer/PKGBUILD\` (pkgver, pkgrel \`1.1\`), build and smoke test (H.264 in the browser), then the testing branch. Until then devices keep ours; a kvmd that needs the newer ustreamer fails the nightly build." ;;
*) echo "usage: upstream-updates.sh linux|u-boot|tf-a|ustreamer" >&2; exit 2 ;;
esac
cur=${REF#v}                          # 7.4-rc5
base=${cur%%-rc*}                     # 7.4
line=$(echo "$base" | cut -d. -f1,2)  # 7.4
re_line="^${line//./\\.}(\\.[0-9]+)?\$"
# shellcheck disable=SC2086 # the patterns are separate arguments
tags=$(git ls-remote --tags --refs "$URL" $PATTERNS \
	| sed 's|.*refs/tags/v||' | grep -E '^[0-9]+\.[0-9]+(\.[0-9]+)?$' | sort -V)
# Newer than what we build? The release of our own -rc counts.
newer() {
	if [ "$1" = "$base" ]; then [ "$cur" != "$base" ]; return; fi
	[ "$(printf '%s\n%s\n' "$base" "$1" | sort -V | tail -1)" = "$1" ]
}
ours=$(echo "$tags" | grep -E "$re_line" | tail -1 || true)
later=$(echo "$tags" | grep -vE "$re_line" | tail -1 || true)
[ -n "$ours" ] && newer "$ours" || ours=
[ -n "$later" ] && newer "$later" || later=
[ -n "$ours$later" ] || { echo "$NAME: nothing newer than $REF" >&2; exit 1; }

# The commit: an annotated tag's ^{} line, or a lightweight tag's own.
commit() { git ls-remote "$URL" "refs/tags/v$1^{}" "refs/tags/v$1" | sort -k2 -r | head -1 | cut -f1; }
row() { echo "| \`v$1\` | \`$(commit "$1")\` | $2 |"; }
echo "$NAME v${ours:-$later} is out (we build $REF)"
where="\`${VAR}_REF\` in \`scripts/versions.env\`"
[ "$VAR" != USTREAMER ] || where="\`packages/ustreamer/PKGBUILD\`"
echo "We build $NAME \`$REF\` ($where). Newer releases:"
echo
echo "| Tag | Commit | What it means |"
echo "| --- | --- | --- |"
[ -z "$ours" ] || row "$ours" "our line ($line): take it"
[ -z "$later" ] || row "$later" "${LATER:-a later line: a port of our changes; can wait}"
echo
echo "Taking one: $HOW"
echo
echo "Opened by the nightly workflow. It updates this issue when a newer release appears, and does not reopen a release whose issue was closed."
