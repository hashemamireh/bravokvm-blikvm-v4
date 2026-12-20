<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="branding/bravokvm-logo-color-dark.svg">
    <img src="branding/bravokvm-logo-color.svg" alt="bravoKVM" height="60">
  </picture>
</p>

# bravoKVM

**A port of PiKVM's kvmd for the BliKVM v4** (MangoPi MCore, Allwinner H616): open firmware for the BliKVM v4, built from public source.

BliCube stopped publishing source for BliKVM 3.x in October 2026. bravoKVM replaces the vendor firmware with:

- mainline U-Boot
- mainline Linux
- PiKVM's kvmd, the software behind PiKVM, with its web UI, so [PiKVM's documentation](https://docs.pikvm.org) applies

bravoKVM is not affiliated with or endorsed by PiKVM or BliCube; see [Trademarks](#trademarks).

- **Working on hardware:**
  - mainline U-Boot and Linux 7.4-rc5, with kernel lockdown and signed modules
  - the web UI end to end: HDMI video (MJPEG), USB keyboard and mouse
  - mass storage: ISOs from the web UI, as CD/DVD (a 6.5 GB Ubuntu ISO booted a PC)
  - Ethernet (100 Mbps; see `docs/ethernet.md`) and Wi-Fi
  - first boot from a freshly written card: keys, certificates, `pikvm.txt`, storage growing to fill the card
- **Not working or not tested yet:** the front-panel LCD, ATX power control (wired up but untested), H.264 video, HDMI audio (the capture chip has it, but kvmd sends audio only with H.264).

## Using bravoKVM

- **Install:** `docs/flashing.md`: write the card, Wi-Fi and other first-boot settings, finding the device, default logins, going back to BliCube's firmware.
- **Secure it:** `docs/securing.md`: passwords, two-factor login, SSH keys, your own TLS certificate, what is reachable.
- **Everything else** works as on PiKVM: see [PiKVM's documentation](https://docs.pikvm.org). The differences are listed at the end of `docs/flashing.md`.
- **Updates:** there is no in-place update yet; flash a newer release image.
- **Security problems:** report them privately, see `SECURITY.md`.

## For developers

Builds run in a Debian VM on a Mac or Linux machine; changes are tried on a board over SSH without rewriting the card (`docs/dev-loop.md`), and `scripts/smoke-test.sh` checks a board after each change. `docs/update-runbook.md` covers taking in new packages, kernels and bootloaders.

### Layout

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
| `patches/linux/` | Kernel patches applied by `build-kernel.sh`: the H616 EPHY clock fix and PiKVM's USB-gadget patches (see its README) |
| `scripts/install-kernel.sh`, `scripts/rootfs-add.sh` | Package a rebuilt kernel and install it, or reinstall our packages and the overlay, in the existing rootfs; then run `build-image.sh` |
| `scripts/check-dts.sh` | Compile the DTS against a Linux source tree |
| `scripts/smoke-test.sh` | Checks a running board over SSH: services, API, USB keyboard/mouse and storage, video, video engine, Ethernet, CPU and watchdog |
| `docs/securing.md`, `docs/update-runbook.md`, `SECURITY.md` | Hardening a device; taking in upstream updates; reporting vulnerabilities |
| `scripts/dev-deploy.sh`, `scripts/uart-send` | Development loop without touching the card: see `docs/dev-loop.md` |
| `local/` | Gitignored per-developer settings for dev images: `local/pikvm.txt` (e.g. Wi-Fi credentials), `local/authorized_keys` (SSH public keys) |
| `scripts/gather-sources.sh` | Collects the complete corresponding source (GPL) for a published image |
| `branding/`, `scripts/rebrand.py` | bravoKVM's logo and icons, and the build step that puts them in place of PiKVM's branding (see `branding/README.md`) |
| `docs/flashing.md` | Writing the card, `pikvm.txt` settings, first boot, default passwords, going back to vendor firmware |
| `docs/TODO.md` | What is left before a public release |
| `scripts/uart-console.py` | Serial console for the board's built-in CH340 (macOS). Reconnects after power cycles and logs to `firmware-images/uart-logs/console.log`. Ctrl-] quits. |
| `docs/PLAN.md` | Architecture, milestones, open questions |
| `packages/`, `scripts/build-packages.sh` | Our own and patched Arch packages (kernel, kvmd platform, ustreamer with the JPEG-to-encoder patch), built in a chroot of the image's package set; `build-rootfs.sh` installs them |
| `scripts/build-repo.sh`, `repo-index.sh`, `repo-publish.sh` | bravoKVM's package repo, which devices update from: stage, sign and index, publish (`docs/update-runbook.md`) |
| `.github/workflows/`, `scripts/ci-build.sh`, `scripts/snapshot.sh` | CI on GitHub's arm64 runners: the whole build for each pull request and change to `testing`, a nightly build with the latest packages, and publishing a tested build's packages |
| `docs/h264.md`, `tools/ve-test/` | H.264 on the video engine: review, plan, results; the engine test program (`ve-h264-test`, MJPEG in, H.264 file out) |
| `docs/hardware.md` | Pin map and vendor firmware facts |
| `docs/ethernet.md` | EMAC1 + AC200/AC300 EPHY notes |
| `reference/vendor-v3.1.0/` | Device trees decompiled from BliCube's v3.1.0 image, for comparison |

### Building

Builds run inside a Debian 13 (arm64) VM managed by [Lima](https://lima-vm.io).

- **Sources and build trees** stay on the VM's own disk (`~/blikvm-work`).
- **The repo** is read through Lima's read-only mount of your home folder.

```sh
limactl start --name=builder --cpus=8 --memory=8 --disk=100 template://debian-13
limactl shell builder -- sudo apt-get install -y build-essential bc bison flex \
  libssl-dev libelf-dev libgnutls28-dev uuid-dev python3-dev python3-setuptools \
  python3-pyelftools python3-libfdt swig device-tree-compiler git cpio rsync kmod \
  libncurses-dev xz-utils dosfstools mtools parted file
limactl shell builder -- sh "$PWD/scripts/fetch-sources.sh"
limactl shell builder -- sh "$PWD/scripts/build-uboot.sh"    # TF-A BL31 + U-Boot
limactl shell builder -- sh "$PWD/scripts/build-kernel.sh"   # Image, modules, DTB
```

Then the root filesystem and the SD card image. These steps need `gnupg`, `libarchive-tools` and `arch-install-scripts` in the VM, and they use `sudo` inside the VM:

```sh
limactl shell builder -- bash "$PWD/scripts/build-rootfs.sh"        # Arch Linux ARM + PiKVM kvmd + v4 overlay
limactl shell builder -- bash "$PWD/scripts/build-packages.sh"      # our packages (packages/), first time and after changes
limactl shell builder -- bash "$PWD/scripts/build-rootfs.sh"        # again, so it installs them (it warns while they are missing)
limactl shell builder -- bash "$PWD/scripts/build-image.sh"         # release -> bravokvm-blikvm-v4.img.xz
limactl shell builder -- bash "$PWD/scripts/build-image.sh" --dev   # dev     -> bravokvm-blikvm-v4-dev.img.xz
```

`scripts/ci-build.sh` runs the whole sequence, as CI does. CI (`.github/workflows/build.yml`) builds every pull request and every change to `testing` on GitHub's arm64 runners; its `image` artifact is a release image. Changes reach `main` only from `testing`, after the smoke test on a board (`docs/update-runbook.md`), so `main` is always tested code.

What `build-rootfs.sh` does:

- **Installs a pinned package set.** `rootfs/packages.lock` records the base tarball and every package's version and sha256. The build installs exactly that set from the local package store and fails on any mismatch. `--refresh` instead takes the current signed tarball and packages from Arch Linux ARM and PiKVM (GPG-checked, keys pinned in `versions.env`) and writes a new lock to `out/packages.lock`; copy it into `rootfs/` and commit it.
- **Installs our packages** (`packages/`): the kernel, the v4's kvmd platform and our ustreamer. Then `rootfs/overlay/`.
- **Updates come from bravoKVM's repo.** Instead of PiKVM's repo, the image's `pacman.conf` has `[bravokvm]`, a GitHub release with our packages and PiKVM's at the versions in `packages.lock`, signed with the project key, which the image trusts. So `pacman -Syu` works as on PiKVM, but a new kvmd reaches devices only after it has passed the smoke test on a v4 (`docs/update-runbook.md`). Arch Linux ARM's packages come from its mirrors.
- **Sets PiKVM's default credentials,** as PiKVM OS does: root `root`, web UI `admin`/`admin`, root SSH login with a password. Override with `ROOT_PASSWD=`, `WEBUI_ADMIN_PASSWD=` and `IPMI_ADMIN_PASSWD=`. The tarball's `alarm` user is removed.
- **Rebrands** the device as bravoKVM (`scripts/rebrand.py`): the web UI's logo, icons and titles, USB device names, and a credit line, "a port of PiKVM's kvmd for the BliKVM v4". Links to PiKVM's documentation stay.
- **Hardening:** a firewall that only lets in kvmd's ports, no LLMNR or mDNS from the resolver, and only the RTL8723DS firmware from `linux-firmware-realtek`.

What `build-image.sh` adds:

- **Release (default):** nothing beyond the rootfs. The kernel boots with `lockdown=integrity debugfs=off`. The finished image is mounted and checked, and the build fails if any dev piece is found: SSH keys, Wi-Fi settings, the test boot slot, baked-in host keys.
- **Dev (`--dev`):** `rootfs/dev-overlay/`, the SSH keys in `local/authorized_keys` (or `AUTHORIZED_KEYS=`), random passwords kept in `~/blikvm-work/out/credentials.txt` in the VM, and `local/pikvm.txt`. Never publish a dev image.

Both write `/etc/bravokvm-build` (profile and git commit) into the image.

On first boot, PiKVM's `kvmd-bootconfig` does three things, as on PiKVM:

- generates SSH host keys and TLS certificates
- grows the mass-storage partition to fill the card
- applies settings from `/boot/pikvm.txt`, for example `WIFI_ESSID=` and `WIFI_PASSWD=`

The root filesystem is read-only, as on PiKVM. Use `rw` / `ro` for maintenance.

Change both passwords after first boot, as PiKVM's docs say: `rw`, `passwd root`, `kvmd-htpasswd set admin`, `ro`.

Pinned upstream versions are in `scripts/versions.env`. Outputs go to `~/blikvm-work/out/` in the VM:

- `u-boot-sunxi-with-spl.bin`: written to the card at 8 KiB
- `Image`
- `sun50i-h616-blikvm-v4.dtb`
- the build logs, plus lists of any config options that did not apply

### Checking the device tree

Needs `dtc` and a C preprocessor:

```sh
scripts/check-dts.sh /path/to/linux
```

The one expected warning, `/soc: node has a reg or ranges property, but no unit name`, comes from the upstream `sun50i-h616.dtsi`.

## Licence

This repository's own work (build scripts, rootfs overlay, documentation) is licensed under the **GNU Affero General Public License v3.0 or later**; see `LICENSE`.

Exceptions:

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

## Trademarks

bravoKVM is an independent project. It is not affiliated with, endorsed by or sponsored by PiKVM LTD or BliCube.

PiKVM® is a registered trademark of PiKVM LTD. BliKVM and BliCube are names and marks of BliCube. They are used here only to say what bravoKVM is built on and which hardware it runs on.
