#!/bin/sh
# The build's tools on Debian or Ubuntu (arm64): the build VM's set, as CI
# installs it.
set -eu
sudo apt-get update -q
sudo apt-get install -y -q --no-install-recommends build-essential bc bison flex \
	libssl-dev libelf-dev libgnutls28-dev uuid-dev python3 python3-dev python3-setuptools \
	python3-pyelftools python3-libfdt swig device-tree-compiler git cpio rsync kmod \
	libncurses-dev xz-utils zstd ccache dosfstools mtools parted fdisk e2fsprogs file curl \
	gnupg libarchive-tools arch-install-scripts
