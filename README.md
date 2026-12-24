<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="branding/bravokvm-logo-color-dark.svg">
    <img src="branding/bravokvm-logo-color.svg" alt="bravoKVM" height="60">
  </picture>
</p>

# bravoKVM

**A port of PiKVM's firmware for the BliKVM v4**.

BliCube stopped publishing the source code for BliKVM since version 3.x in October 2026. bravoKVM allows you to replace BliCube's firmware with PiKVM's open source firmware. [PiKVM's documentation](https://docs.pikvm.org) applies.

## What works

Tested on a BliKVM v4:

| | |
| --- | --- |
| **Video** | HDMI capture up to 1080p, as H.264 (WebRTC, about 25 fps) or MJPEG |
| **Audio** | HDMI audio, with H.264 video ([Mac targets may need a reboot](docs/h264.md)) |
| **Keyboard and mouse** | Over USB, including waking a sleeping computer |
| **Virtual drive** | Boot the computer from an ISO, as a CD or DVD |
| **Network** | Ethernet (100 Mbps) and Wi-Fi |
| **Front panel** | Display with the device's address, a QR code for the web UI and status; both buttons; status LED |
| **Clock** | Keeps time without power, if a coin cell is fitted |

**Not tested yet:**

- **ATX power control** (power and reset buttons, power and disk LEDs). It is
  set up, but has never been tried on a real PC. If you can try it, please
  [tell us](https://github.com/hashemamireh/bravokvm-blikvm-v4/issues).
- **VNC and IPMI.** Both are off by default.
- **Updating to a new kernel or kvmd without reflashing.** Updating from 0.1.0
  to 0.1.1 worked, but neither of them changed.

**Not supported:** Bluetooth, which is turned off.

## Install

You need a microSD card of 8 GB or more. Alternatively, you can flash over the existing firmware on the microSD card that came with the device.

1. [**Download the latest image**](https://github.com/hashemamireh/bravokvm-blikvm-v4/releases/latest/download/bravokvm-blikvm-v4.img.xz)
   (`bravokvm-blikvm-v4.img.xz`), or
   [build it yourself](#build-it-yourself-locally). What changed is in the
   [release notes](https://github.com/hashemamireh/bravokvm-blikvm-v4/releases/latest).
2. Write it to the card with a tool like [balenaEtcher](https://etcher.balena.io/).
3. If you are planning to use Wi-Fi from the start, add the SSID and password to `pikvm.txt` once the card is flashed ([more details](docs/flashing.md#3-settings-in-pikvmtxt-optional)).
4. Put the card in, connect HDMI, USB and Ethernet, and power on. The first
   boot takes a few minutes; do not unplug it.
5. Open the address shown on the front display, `https://<address>/`, and log
   in as `admin` with the password `admin`. Your browser warns about the
   certificate, because the device made it itself; accept it.
6. **Change both default passwords.** Until you do, anyone on your network can
   log in. Open **Terminal** in the web UI and run `su -`, or connect with
   `ssh root@<address>`. Either way the password is `root`. Then run these one
   at a time:

   ```sh
   rw                        # make the system writable
   passwd root               # new password for SSH
   kvmd-htpasswd set admin   # new password for the web UI
   ro                        # read-only again
   ```

> [!WARNING]
> Never expose the device directly to the internet. For remote access, use a
> VPN such as Tailscale, Headscale, or WireGuard.

[**Flashing and first boot**](docs/flashing.md) has every step in detail:
checking the download, all the `pikvm.txt` settings, other ways to find the
device, and the differences from PiKVM.

## Update

Over SSH, as on PiKVM:

```sh
rw
pacman -Syu
reboot
```

After the restart, the system is read-only again. If you run `ro` instead, it
may say `mount point is busy`: restart the device then.

Updates are signed. PiKVM's software, the kernel and our own packages reach
devices only after a test on a BliKVM v4.

## Build it yourself locally

The build needs an arm64 processor. If your computer has an Intel or AMD one,
let [GitHub build it](#on-windows-or-an-intel-or-amd-computer).

### On an Apple Silicon Mac

You need [Lima](https://lima-vm.io) and this repository cloned into your home
folder. In its folder:

```sh
limactl start --name=builder --cpus=8 --memory=8 --disk=100 template://debian-13
limactl shell builder -- sh "$PWD/scripts/ci-deps.sh"
limactl shell builder -- bash "$PWD/scripts/ci-build.sh"
limactl copy builder:blikvm-work/out/bravokvm-blikvm-v4.img.xz .
```

### On arm64 Linux

On Debian 13 or Ubuntu 24.04, in the cloned repository:

```sh
sh scripts/ci-deps.sh     # installs the build tools
bash scripts/ci-build.sh  # uses sudo
```

The image is `~/blikvm-work/out/bravokvm-blikvm-v4.img.xz`.

## Build it yourself on GitHub

If you don't have access to an arm64 Linux machine or an Apple Silicon Mac (e.g. Windows and/or AMD/Intel PC), GitHub can build it for you in your own fork of this repository:

1. [Fork this repository](https://github.com/hashemamireh/bravokvm-blikvm-v4/fork).
2. In your fork, open **Actions** and turn workflows on.
3. Choose **build**, then **Run workflow**. It takes about an hour.
4. Open the finished run and download **image**. Unzip it: the
   `bravokvm-blikvm-v4.img.xz` inside is what you write to the card.

[**Building and developing**](docs/development.md) covers rebuilding one part,
trying changes on a board, and how the repository is laid out.

## More

- [Securing the device](docs/securing.md): passwords, two-factor login, SSH
  keys, your own TLS certificate
- [Hardware reference](docs/hardware.md): pins and chips
- [What is left to do](docs/TODO.md)
- Found a bug? [Open an issue](https://github.com/hashemamireh/bravokvm-blikvm-v4/issues).
  For a security problem, see [`SECURITY.md`](SECURITY.md).

## Acknowledgements

bravoKVM would not be possible without other open-source projects. To highlight a few:

- **[PiKVM](https://pikvm.org)**, by Maxim Devaev and contributors: kvmd,
  ustreamer, the web UI and the USB patches. This is what you use every day;
  bravoKVM only brings it to the BliKVM v4. You can support the PiKVM project by donating on
[Patreon](https://www.patreon.com/pikvm) or [Ko-fi](https://ko-fi.com/pikvm), or
[buying one of their devices](https://pikvm.org/buy)
- **[USA-RedDragon/blikvm](https://github.com/USA-RedDragon/blikvm)**, by Jacob
  McSwain: the open driver for the video engine, and a USB sleep and wake fix.
- **[Hardened BliKVM](https://github.com/woffko/Hardened-BliKVM)**, by woffko:
  the H.264 encoder at the heart of that driver.
- **James Hilliard**, who wrote the Linux drivers and fixes that make Ethernet
  work on this board.
- **[Arch Linux ARM](https://archlinuxarm.org)**, the system underneath, and
  the Linux, U-Boot, Trusted Firmware-A and
  [linux-sunxi](https://linux-sunxi.org) developers. You can support Arch Linux ARM  by [donating](https://archlinuxarm.org/about/donate).
## Licence

AGPL v3.0 or later ([`LICENSE`](LICENSE)). The device tree, kernel patches and
some configuration are under the GPL;
[the details](docs/development.md#licensing) list which. The firmware image
bundles many separately licensed programs, and each keeps its own licence.

## Trademarks

bravoKVM™ is a trademark of Hashem Amireh. bravoKVM is an independent project.
It is not affiliated with, endorsed by or sponsored by PiKVM LTD or BliCube.

PiKVM® is a registered trademark of PiKVM LTD. BliKVM and BliCube are names and
marks of BliCube. They are used here only to say what bravoKVM is built on and
which hardware it runs on.
