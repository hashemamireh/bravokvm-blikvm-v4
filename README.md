# blikvm-v4-open

Open-source firmware for the **BliKVM v4** (MangoPi MCore, Allwinner H616).

BliCube stopped publishing source for BliKVM 3.x in October 2026. This project replaces the vendor firmware with one built entirely from public source:

- mainline U-Boot
- mainline Linux
- PiKVM's kvmd

**Status:** M3 in progress (2026-12-05).

- **Working on hardware:**
  - mainline U-Boot and Linux 7.4-rc5
  - kvmd, nginx, webterm and kvmd-otg (USB keyboard/mouse devices present)
  - HDMI capture device link
  - Wi-Fi
  - **Ethernet**, 100 Mbps, stable; see `docs/ethernet.md`
- **Not yet tested:** ATX pins, mass storage with real ISOs, and the web UI end to end.
- **SD image:** the 2026-12-05 build includes the Ethernet fix. It was checked file by file, but not yet booted from a freshly written card.

## Layout

| Path | What |
| --- | --- |
| `dts/sun50i-h616-blikvm-v4.dts` | Board device tree for mainline Linux v7.4+ |
| `configs/u-boot/blikvm_v4_defconfig` | U-Boot board config (H616, DDR3, AXP313A, microSD only) |
| `configs/linux/blikvm-v4.config` | Kernel config fragment merged onto arm64 `defconfig` |
| `rootfs/overlay/` | Files laid over Arch Linux ARM: v4 kvmd platform (`usr/lib/kvmd/main.yaml`, udev rules), fstab, extlinux.conf, sshd policy |
| `scripts/versions.env` | Pinned TF-A / U-Boot / Linux versions, rootfs sources and signing keys |
| `scripts/fetch-sources.sh`, `build-*.sh` | Fetch and build (run inside the VM) |
| `patches/linux/` | Kernel patches applied by `build-kernel.sh`: the H616 EPHY clock fix and PiKVM's USB-gadget patches (see its README) |
| `scripts/install-kernel.sh` | Swap a rebuilt kernel, DTB and modules into the existing rootfs, then run `build-image.sh` |
| `scripts/check-dts.sh` | Compile the DTS against a Linux source tree |
| `scripts/dev-deploy.sh`, `scripts/uart-send` | Development loop without touching the card: see `docs/dev-loop.md` |
| `local/` | Gitignored per-developer settings: `local/pikvm.txt` (Wi-Fi credentials) |
| `scripts/uart-console.py` | Serial console for the board's built-in CH340 (macOS). Reconnects after power cycles and logs to `firmware-images/uart-logs/console.log`. Ctrl-] quits. |
| `docs/PLAN.md` | Architecture, milestones, open questions |
| `docs/hardware.md` | Pin map and vendor firmware facts |
| `docs/ethernet.md` | EMAC1 + AC200/AC300 EPHY notes |
| `reference/vendor-v3.1.0/` | Device trees decompiled from BliCube's v3.1.0 image, for comparison |

## Building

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
limactl shell builder -- env AUTHORIZED_KEYS=/Users/<you>/.ssh/<key>.pub \
  bash "$PWD/scripts/build-rootfs.sh"   # Arch Linux ARM + PiKVM kvmd + v4 overlay
limactl shell builder -- bash "$PWD/scripts/build-image.sh"   # -> blikvm-v4-open.img(.xz)
```

What `build-rootfs.sh` does:

- **Verifies the tarball.** It checks the Arch Linux ARM tarball's GPG signature against the key fingerprint pinned in `versions.env`.
- **Uses PiKVM's repo.** It adds PiKVM's package repo (`rpi4-aarch64`, signing key pinned) and installs current kvmd, kvmd-webterm and the read-only-root helpers.
- **Installs our parts:** the v4 platform files from `rootfs/overlay/`, our kernel and our modules.
- **Removes default credentials.** It deletes the tarball's `alarm` user and sets random root and web-admin passwords. These are written only to `~/blikvm-work/out/credentials.txt` in the VM.
- **SSH is key-only.** Without `AUTHORIZED_KEYS`, SSH login is impossible until a key is added.

On first boot, PiKVM's `kvmd-bootconfig` does three things:

- generates SSH host keys and TLS certificates
- grows the mass-storage partition to fill the card
- applies settings from `/boot/pikvm.txt`, for example `WIFI_ESSID=` and `WIFI_PASSWD=`

The root filesystem is read-only, as on PiKVM. Use `rw` / `ro` for maintenance.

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
| `rootfs/overlay/usr/lib/kvmd/main.yaml` | GPL-3.0-or-later | Derived from PiKVM's kvmd platform configs |

The firmware image bundles many separately licensed programs (Linux, U-Boot, TF-A, PiKVM's kvmd, Arch Linux ARM packages); each keeps its own licence.
