#!/bin/bash
# The steps of the publish workflow that decide what is released and make
# the GitHub release. A release is one tested build run of testing under a
# version number: its image, checksum and complete source are the release's
# files, its packages the repo devices update from (repo-site.sh).
#
#   release.sh check <run> <version>        is this fit to release? Prints
#                                           sha=<the run's commit>
#   release.sh draft <version> <sha> <dir>  make the release as a draft, with
#                                           the files in <dir>
#   release.sh publish <version>            make the draft public, as the
#                                           latest release
#
# Needs gh (GH_TOKEN) and, for check, the whole history of main as HEAD.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/versions.env
CMD=${1:-}
GH="gh --repo $GITHUB_REPO"
IMG=bravokvm-blikvm-v4.img.xz                    # the README links to these names:
SOURCES=bravokvm-blikvm-v4-sources.tar           # keep them the same in every release
die() { echo "$*" >&2; exit 1; }
version_ok() { [[ $1 =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || die "the version must look like 1.0.0, not '$1'"; }

case $CMD in
check)
	run=${2:-} v=${3:-}
	version_ok "$v"
	tags=$(git ls-remote --tags --refs "https://github.com/$GITHUB_REPO" 'v*' | sed 's|.*refs/tags/v||')
	last=$(grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' <<< "$tags" | sort -V | tail -1 || true)
	if [ -n "$last" ]; then
		[ "$v" != "$last" ] && [ "$(printf '%s\n' "$last" "$v" | sort -V | tail -1)" = "$v" ] \
			|| die "version $v is not newer than the last release, $last"
	fi
	[[ $run =~ ^[0-9]+$ ]] || die "the run ID must be a number"
	r=$($GH run view "$run" --json workflowName,headBranch,conclusion,event,headSha \
		--jq '"\(.workflowName) \(.headBranch) \(.conclusion) \(.event) \(.headSha)"')
	echo "run $run: $r" >&2
	sha=${r##* }
	case ${r% *} in
		"build testing success push"|"build testing success workflow_dispatch") ;;
		*) die "not a successful build run on testing" ;;
	esac
	# The release's tag belongs on main.
	git merge-base --is-ancestor "$sha" HEAD 2>/dev/null \
		|| die "the run's commit is not in main yet: merge testing into main first"
	# The workflow runs main's scripts, and gathers the sources of main's
	# package set. versions.env also has the update address, which is
	# written into the image.
	changed=$(git diff --name-only "$sha" HEAD -- rootfs/packages.lock packages scripts/versions.env)
	[ -z "$changed" ] || die "main has changed since this build, so release a newer one:
$changed"
	have=$($GH api "repos/$GITHUB_REPO/actions/runs/$run/artifacts" --jq '.artifacts[] | select(.expired | not) | .name')
	for a in image repo logs; do
		grep -qx "$a" <<< "$have" \
			|| die "the run has no '$a' (documentation-only changes build nothing, and GitHub deletes images after 30 days): run the build workflow on testing"
	done
	echo "sha=$sha"
	;;
draft)
	v=${2:-} sha=${3:-} dir=${4:-}
	version_ok "$v"
	(cd "$dir" && sha256sum -c "$IMG.sha256")
	size=$(wc -c < "$dir/$SOURCES")
	[ "$size" -lt $((2 * 1024 * 1024 * 1024)) ] || die "$SOURCES is $size bytes; GitHub takes files under 2 GiB"
	# A draft an earlier, failed try left behind. Never a public release.
	case $($GH release view "v$v" --json isDraft --jq .isDraft 2>/dev/null || true) in
		true) $GH release delete "v$v" --yes ;;
		false) die "v$v is already released" ;;
	esac
	notes=$(mktemp)
	trap 'rm -f "$notes"' EXIT
	kvmd=$(git show "$sha:rootfs/packages.lock" | awk '$1 == "pkg" && $2 == "kvmd" { sub(/-[^-]*$/, "", $3); print $3 }')
	linux=$(git show "$sha:scripts/versions.env" | sed -n 's/^LINUX_REF=v//p')
	cat > "$notes" <<EOF
PiKVM's kvmd $kvmd on Linux $linux, for the BliKVM v4.

- **New install:** download \`$IMG\` and follow [Flashing](https://github.com/$GITHUB_REPO/blob/v$v/docs/flashing.md).
- **Already on bravoKVM:** run \`rw\`, \`pacman -Syu\`, \`ro\` as root, then \`reboot\`. There is nothing to download here.

\`$SOURCES\` is the complete source code of everything in the image. You do not need it to use bravoKVM.
EOF
	args=()
	# The merged pull requests since the last release.
	last=$($GH release list --exclude-drafts --exclude-pre-releases --limit 1 --json tagName --jq '.[0].tagName // ""')
	[ -z "$last" ] || args=(--generate-notes --notes-start-tag "$last")
	$GH release create "v$v" --draft --target "$sha" --title "bravoKVM $v" --notes-file "$notes" ${args[@]+"${args[@]}"} \
		"$dir/$IMG" "$dir/$IMG.sha256" "$dir/$SOURCES"
	;;
publish)
	v=${2:-}
	version_ok "$v"
	$GH release edit "v$v" --draft=false --latest
	echo "https://github.com/$GITHUB_REPO/releases/tag/v$v"
	;;
*) die "usage: release.sh check|draft|publish ..." ;;
esac
