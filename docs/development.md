# Building and developing bravoKVM

- **Just want your own image?** [Build everything](#build-everything), below.
- **Changing the kernel or device tree?** [`dev-loop.md`](dev-loop.md): try it on a board without rewriting the card.
- **Taking in new packages, kernels or bootloaders, and publishing updates?** [`update-runbook.md`](update-runbook.md).
- **What is left to do:** [`TODO.md`](TODO.md).

## Branches and CI

Open pull requests against `testing`. CI (`.github/workflows/build.yml`)
checks every pull request with `scripts/lint.sh`, and builds every change to
`testing` on GitHub's arm64 runners; its `image` artifact is a release image.
Pull requests from forks are built before they are merged, too. Changes reach `main` only
from `testing`, after the smoke test on a board, so `main` is always tested
code. [`update-runbook.md`](update-runbook.md) has the whole path, from a
pull request to devices.

`scripts/lint.sh` runs the same quick checks locally (it needs `shellcheck`
and `actionlint`). `scripts/smoke-test.sh <board-address>` checks a running board over SSH. Run
it after every change.

## Build everything

You need an arm64 machine: an Apple Silicon Mac, or arm64 Linux. The kernel
and bootloader are compiled natively, and the root filesystem is set up by
running its own arm64 programs, so an x86 machine cannot build it. Without
one, run the build workflow in a fork, on GitHub's arm64 runners (see the
[README](../README.md#on-windows-or-an-intel-or-amd-computer)).

Clone the repository with its full history (package versions count commits).

**On a Mac,** the build runs in a Debian 13 VM managed by
[Lima](https://lima-vm.io), which reads the repository through its read-only
mount of your home folder. Sources and build trees stay on the VM's own disk,
in `~/blikvm-work`.

```sh
limactl start --name=builder --cpus=8 --memory=8 --disk=100 template://debian-13
limactl shell builder -- sh "$PWD/scripts/ci-deps.sh"      # the build tools
limactl shell builder -- bash "$PWD/scripts/ci-build.sh"   # everything
limactl copy builder:blikvm-work/out/bravokvm-blikvm-v4.img.xz .
```

**On arm64 Debian 13 or Ubuntu 24.04** (what CI uses), run the two scripts
directly: `sh scripts/ci-deps.sh`, then `bash scripts/ci-build.sh`. They use
`sudo`, for the root filesystem and the image.

The image lands in `~/blikvm-work/out/`. `ci-build.sh` builds the pinned versions, as CI does: the bootloader, the
kernel, our packages, the image and the package repo. Package files that Arch
Linux ARM's mirrors no longer carry come from the lock's snapshot, a release
of this repository (`scripts/snapshot.sh`).

## Step by step

After changing one part, rerun only its step and the ones after it:

```sh
limactl shell builder -- sh "$PWD/scripts/fetch-sources.sh"         # TF-A, U-Boot and Linux at their pinned commits
limactl shell builder -- sh "$PWD/scripts/build-uboot.sh"           # TF-A BL31 + U-Boot
limactl shell builder -- sh "$PWD/scripts/build-kernel.sh"          # Image, modules, DTB
limactl shell builder -- bash "$PWD/scripts/snapshot.sh" fetch      # the package files the lock pins
limactl shell builder -- bash "$PWD/scripts/build-rootfs.sh"        # first time: a base for the next step
limactl shell builder -- bash "$PWD/scripts/build-packages.sh"      # our packages (packages/)
limactl shell builder -- bash "$PWD/scripts/build-rootfs.sh"        # again, now with our packages
limactl shell builder -- bash "$PWD/scripts/build-image.sh"         # release -> bravokvm-blikvm-v4.img.xz
limactl shell builder -- bash "$PWD/scripts/build-image.sh" --dev   # dev     -> bravokvm-blikvm-v4-dev.img.xz
```

What `build-rootfs.sh` does:

- **Installs a pinned package set.** `rootfs/packages.lock` records the base tarball and every package's version and sha256. The build installs exactly that set from the local package store and fails on any mismatch. `--refresh` instead takes the current signed tarball and packages from Arch Linux ARM and PiKVM (GPG-checked, keys pinned in `versions.env`) and writes a new lock to `out/packages.lock`; copy it into `rootfs/` and commit it.
- **Installs our packages** (`packages/`): the kernel, the v4's kvmd platform and our ustreamer. Then `rootfs/overlay/`.
- **Updates come from bravoKVM's repo.** Instead of PiKVM's repo, the image's `pacman.conf` has `[bravokvm]`, our GitHub Pages site with our packages and PiKVM's at the versions in `packages.lock`, signed with the project key, which the image trusts. So `pacman -Syu` works as on PiKVM, but a new kvmd reaches devices only after it has passed the smoke test on a v4 (`docs/update-runbook.md`). Arch Linux ARM's packages come from its mirrors.
- **Sets PiKVM's default credentials,** as PiKVM OS does: root `root`, web UI `admin`/`admin`, root SSH login with a password. Override with `ROOT_PASSWD=`, `WEBUI_ADMIN_PASSWD=` and `IPMI_ADMIN_PASSWD=`. The tarball's `alarm` user is removed.
- **Rebrands** the device as bravoKVM (`scripts/rebrand.py`): the web UI's logo, icons and titles, USB device names, and a credit line, "a port of PiKVM's kvmd for the BliKVM v4". Links to PiKVM's documentation stay.
- **Hardening:** a firewall that only lets in kvmd's ports, no LLMNR or mDNS from the resolver, and only the RTL8723DS firmware from `linux-firmware-realtek`.

What `build-image.sh` adds:

- **Release (default):** nothing beyond the rootfs. The kernel boots with `lockdown=integrity debugfs=off`. The finished image is mounted and checked, and the build fails if any dev piece is found: SSH keys, Wi-Fi settings, the test boot slot, baked-in private keys (SSH, TLS, pacman).
- **Dev (`--dev`):** `rootfs/dev-overlay/`, the SSH keys in `local/authorized_keys` (or `AUTHORIZED_KEYS=`), random passwords kept in `~/blikvm-work/out/credentials.txt` in the VM, and `local/pikvm.txt`. Never publish a dev image.

Both write `/etc/bravokvm-build` (profile and git commit) into the image.

Pinned upstream versions are in `scripts/versions.env`. Outputs go to `~/blikvm-work/out/` in the VM:

- `u-boot-sunxi-with-spl.bin`: written to the card at 8 KiB
- `Image`
- `sun50i-h616-blikvm-v4.dtb`
- the build logs, plus lists of any config options that did not apply

## Checking the device tree

Needs `dtc` and a C preprocessor:

```sh
scripts/check-dts.sh /path/to/linux
```

The one expected warning, `/soc: node has a reg or ranges property, but no unit name`, comes from the upstream `sun50i-h616.dtsi`.

## Layout

| Path | What |
| --- | --- |
| `dts/sun50i-h616-blikvm-v4.dts` | Board device tree for mainline Linux v7.4+ |
| `configs/u-boot/blikvm_v4_defconfig` | U-Boot board config (H616, DDR3, AXP313A, microSD only) |
| `configs/linux/blikvm-v4.config` | Kernel config fragment merged onto arm64 `defconfig` |
| `packages/kvmd-platform-blikvm-v4/` | The v4's kvmd platform package: `main.yaml`, udev rules, front-panel display (`usr/lib/blikvm/lcd`), status LED, firewall drop-ins, network, watchdog and journal settings, and a pacman hook that reapplies the rebranding after kvmd updates |
| `packages/linux-blikvm-v4/` | The kernel package: `Image`, DTB, signed modules and the release `extlinux.conf`, from `build-kernel.sh`'s build |
| `rootfs/overlay/` | Our versions of other packages' configuration, laid over the image: kvmd's Janus config (HDMI audio), the firewall ruleset (`etc/nftables.conf`), fstab, hostname, `pikvm.txt`. Updates keep them. |
| `rootfs/dev-overlay/` | Added to dev images only: boot menu with the test slot, key-only SSH, `mii-dump` |
| `rootfs/packages.lock` | The exact package set (and base tarball) of the root filesystem, with sha256s |
| `scripts/versions.env` | Pinned TF-A / U-Boot / Linux versions, rootfs sources and signing keys |
| `scripts/fetch-sources.sh`, `build-*.sh` | Fetch and build (run inside the VM) |
| `patches/linux/` | Kernel patches applied by `build-kernel.sh`: Ethernet clocking, the H.264 encoder, and PiKVM's USB-gadget patches (its README says where each comes from and why) |
| `scripts/install-kernel.sh`, `scripts/rootfs-add.sh` | Package a rebuilt kernel and install it, or reinstall our packages and the overlay, in the existing rootfs; then run `build-image.sh` |
| `scripts/check-dts.sh` | Compile the DTS against a Linux source tree |
| `scripts/smoke-test.sh` | Checks a running board over SSH: services, API, USB keyboard/mouse and storage, video, video engine, Ethernet, CPU and watchdog |
| `docs/securing.md`, `docs/update-runbook.md`, `SECURITY.md` | Hardening a device; taking in upstream updates; reporting vulnerabilities |
| `scripts/dev-deploy.sh`, `scripts/uart-send` | Development loop without touching the card: see `docs/dev-loop.md` |
| `local/` | Gitignored per-developer settings for dev images: `local/pikvm.txt` (e.g. Wi-Fi credentials), `local/authorized_keys` (SSH public keys) |
| `scripts/gather-sources.sh`, `srcpkg.sh` | Collect the complete corresponding source (GPL) for a published image |
| `scripts/release.sh` | The publish workflow's checks, and making the GitHub release |
| `branding/`, `scripts/rebrand.py` | bravoKVM's logo and icons, and the build step that puts them in place of PiKVM's branding (see `branding/README.md`) |
| `docs/flashing.md` | Writing the card, `pikvm.txt` settings, first boot, default passwords, going back to vendor firmware |
| `docs/TODO.md` | What is left before a public release |
| `scripts/uart-console.py` | Serial console for the board's built-in CH340 (macOS). Reconnects after power cycles and logs to `firmware-images/uart-logs/console.log`. Ctrl-] quits. |
| `docs/PLAN.md` | The original plan (December 2026): architecture, milestones |
| `packages/`, `scripts/build-packages.sh` | Our own and patched Arch packages (kernel, kvmd platform, ustreamer with the JPEG-to-encoder patch), built in a chroot of the image's package set; `build-rootfs.sh` installs them |
| `scripts/build-repo.sh`, `repo-index.sh`, `repo-site.sh` | bravoKVM's package repo, which devices update from: stage, sign and index, make the website (`docs/update-runbook.md`) |
| `.github/workflows/`, `scripts/ci-build.sh`, `scripts/snapshot.sh` | CI on GitHub's arm64 runners: quick checks for each pull request, the whole build for each change to `testing`, a build with the latest packages when PiKVM has new ones and every Sunday, and releasing a tested build |
| `docs/h264.md`, `tools/ve-test/` | H.264 on the video engine: review, plan, results; the engine test program (`ve-h264-test`, MJPEG in, H.264 file out) |
| `docs/hardware.md` | Pin map and vendor firmware facts |
| `docs/ethernet.md` | EMAC1 + AC200/AC300 EPHY notes |
| `reference/vendor-v3.1.0/` | Device trees decompiled from BliCube's v3.1.0 image, for comparison |

## Licensing

This repository's own work is under the AGPL v3.0 or later (`LICENSE`), except:

| Path | Licence | Why |
| --- | --- | --- |
| `dts/` | GPL-2.0-or-later | Linux device tree |
| `patches/linux/` | GPL-2.0 | Patches to the Linux kernel; third-party patches keep their authors' terms |
| `configs/linux/` | GPL-2.0 | Linux kernel config |
| `configs/u-boot/` | GPL-2.0-or-later | U-Boot config |
| `reference/vendor-v3.1.0/` | GPL-2.0 | Decompiled from BliCube's Linux and U-Boot device trees |
| `packages/kvmd-platform-blikvm-v4/files/usr/lib/kvmd/main.yaml` | GPL-3.0-or-later | Derived from PiKVM's kvmd platform configs |

The firmware image bundles many separately licensed programs (Linux, U-Boot, TF-A, PiKVM's kvmd, Arch Linux ARM packages); each keeps its own licence. `scripts/gather-sources.sh` collects their complete source for publication next to an image: every package's build recipe, its upstream tarballs and patches, and git or Mercurial sources as trees at the exact pinned revision (without history; `SOURCES.txt` in each package names the revision).

Per-file licensing is recorded in `REUSE.toml` (licence texts in `LICENSES/`); `reuse lint` checks it.
