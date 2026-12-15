#!/bin/bash
# Package the current build-kernel.sh output (linux-blikvm-v4) and install
# it in the already built rootfs. Much faster than rerunning build-rootfs.sh
# when only the kernel or device tree changed. Follow with build-image.sh.
set -euo pipefail
D=$(dirname "$0")
bash "$D/build-packages.sh" linux-blikvm-v4
bash "$D/rootfs-add.sh"
