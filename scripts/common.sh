# Shared settings for the build scripts. Run them inside the Linux build VM.
set -eu
REPO=$(cd "$(dirname "$0")/.." && pwd)
. "$REPO/scripts/versions.env"
# Sources and build trees live on the VM's own (case-sensitive) disk,
# never in the synced project folder.
WORK=${WORK:-$HOME/blikvm-work}
SRC=$WORK/src
OUT=$WORK/out
JOBS=${JOBS:-$(nproc)}
mkdir -p "$SRC" "$OUT"
log() { printf '\n==> %s\n' "$*"; }
