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
| `rootfs/overlay/` | Files laid over Arch Linux ARM: v4 kvmd platform (`usr/lib/kvmd/main.yaml`, udev rules), fstab, release extlinux.conf, firewall (`etc/nftables.conf`), resolver settings |
| `rootfs/dev-overlay/` | Added to dev images only: boot menu with the test slot, key-only SSH, `mii-dump` |
| `rootfs/packages.lock` | The exact package set (and base tarball) of the root filesystem, with sha256s |
| `scripts/versions.env` | Pinned TF-A / U-Boot / Linux versions, rootfs sources and signing keys |
| `scripts/fetch-sources.sh`, `build-*.sh` | Fetch and build (run inside the VM) |
| `patches/linux/` | Kernel patches applied by `build-kernel.sh`: the H616 EPHY clock fix and PiKVM's USB-gadget patches (see its README) |
| `scripts/install-kernel.sh` | Swap a rebuilt kernel, DTB and modules into the existing rootfs, then run `build-image.sh` |
| `scripts/check-dts.sh` | Compile the DTS against a Linux source tree |
| `scripts/dev-deploy.sh`, `scripts/uart-send` | Development loop without touching the card: see `docs/dev-loop.md` |
| `local/` | Gitignored per-developer settings for dev images: `local/pikvm.txt` (e.g. Wi-Fi credentials), `local/authorized_keys` (SSH public keys) |
| `scripts/gather-sources.sh` | Collects the complete corresponding source (GPL) for a published image |
| `docs/flashing.md` | Writing the card, `pikvm.txt` settings, first boot, default passwords, going back to vendor firmware |
| `docs/TODO.md` | What is left before a public release |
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
limactl shell builder -- bash "$PWD/scripts/build-rootfs.sh"        # Arch Linux ARM + PiKVM kvmd + v4 overlay
limactl shell builder -- bash "$PWD/scripts/build-image.sh"         # release -> blikvm-v4-open.img.xz
limactl shell builder -- bash "$PWD/scripts/build-image.sh" --dev   # dev     -> blikvm-v4-open-dev.img.xz
```

What `build-rootfs.sh` does:

- **Installs a pinned package set.** `rootfs/packages.lock` records the base tarball and every package's version and sha256. The build installs exactly that set from the local package store and fails on any mismatch. `--refresh` instead takes the current signed tarball and packages from Arch Linux ARM and PiKVM (GPG-checked, keys pinned in `versions.env`) and writes a new lock to `out/packages.lock`; copy it into `rootfs/` and commit it.
- **Uses PiKVM's repo.** The image keeps PiKVM's package repo (`rpi4-aarch64`, signing key pinned), so `pacman -Syu` works on the device.
- **Installs our parts:** the v4 platform files from `rootfs/overlay/`, our kernel and our modules.
- **Sets PiKVM's default credentials,** as PiKVM OS does: root `root`, web UI `admin`/`admin`, root SSH login with a password. Override with `ROOT_PASSWD=`, `WEBUI_ADMIN_PASSWD=` and `IPMI_ADMIN_PASSWD=`. The tarball's `alarm` user is removed.
- **Hardening:** a firewall that only lets in kvmd's ports, no LLMNR or mDNS from the resolver, and only the RTL8723DS firmware from `linux-firmware-realtek`.

What `build-image.sh` adds:

- **Release (default):** nothing beyond the rootfs. The kernel boots with `lockdown=integrity debugfs=off`. The finished image is mounted and checked, and the build fails if any dev piece is found: SSH keys, Wi-Fi settings, the test boot slot, baked-in host keys.
- **Dev (`--dev`):** `rootfs/dev-overlay/`, the SSH keys in `local/authorized_keys` (or `AUTHORIZED_KEYS=`), random passwords kept in `~/blikvm-work/out/credentials.txt` in the VM, and `local/pikvm.txt`. Never publish a dev image.

Both write `/etc/blikvm-build` (profile and git commit) into the image.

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

The firmware image bundles many separately licensed programs (Linux, U-Boot, TF-A, PiKVM's kvmd, Arch Linux ARM packages); each keeps its own licence. `scripts/gather-sources.sh` collects their complete source for publication next to an image: every package's build recipe, its upstream tarballs and patches, and git or Mercurial sources as trees at the exact pinned revision (without history; `SOURCES.txt` in each package names the revision).

Per-file licensing is recorded in `REUSE.toml` (licence texts in `LICENSES/`); `reuse lint` checks it.
