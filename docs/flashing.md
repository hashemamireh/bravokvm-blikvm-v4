# Flashing and first boot

How to put bravoKVM on a BliKVM v4, set it up, and go back to
BliCube's firmware. The board boots only from its microSD card (the eMMC is
unused), so the firmware is whatever card is in the slot.

Once the device is up, PiKVM's documentation applies: the same web UI,
credentials and `pikvm.txt` settings. The differences are listed at the end.

## You need

- a microSD card of **8 GB or more** (the image is 4.8 GB; the rest of the card
  becomes storage for ISO images)
- a card reader
- **a spare card.** Keep BliCube's original card as it is: putting it back is
  how you return to the vendor firmware.

## 1. Check the download

(Built the image yourself? Go to step 2.)

Download [`bravokvm-blikvm-v4.img.xz`](https://github.com/hashemamireh/bravokvm-blikvm-v4/releases/latest/download/bravokvm-blikvm-v4.img.xz)
and [`bravokvm-blikvm-v4.img.xz.sha256`](https://github.com/hashemamireh/bravokvm-blikvm-v4/releases/latest/download/bravokvm-blikvm-v4.img.xz.sha256)
from the [latest release](https://github.com/hashemamireh/bravokvm-blikvm-v4/releases/latest)
into one folder, then:

```bash
shasum -a 256 -c bravokvm-blikvm-v4.img.xz.sha256    # macOS
sha256sum -c bravokvm-blikvm-v4.img.xz.sha256        # Linux
```

It must print `bravokvm-blikvm-v4.img.xz: OK`.

Use the image without `-dev` in its name. A `-dev` image is for development
only: it holds a developer's SSH key and settings.

## 2. Write the card

**With an app:** [Raspberry Pi Imager](https://www.raspberrypi.com/software/)
(*Choose OS → Use custom*, then pick the `.img.xz`) or
[balenaEtcher](https://etcher.balena.io/). Both read `.img.xz` directly. If
Raspberry Pi Imager offers *OS customisation*, choose **No**: its settings are
for Raspberry Pi OS and do nothing here.

**From a terminal, macOS:** find the card's disk number first, and make sure
it is the card: writing to the wrong disk destroys its contents.

```bash
diskutil list
```

```bash
diskutil unmountDisk /dev/diskN
```

```bash
xz -dc bravokvm-blikvm-v4.img.xz | sudo dd of=/dev/rdiskN bs=4m
```

**From a terminal, Linux:** find the card with `lsblk`, then:

```bash
xz -dc bravokvm-blikvm-v4.img.xz | sudo dd of=/dev/sdX bs=4M conv=fsync status=progress
```

## 3. Settings in `pikvm.txt` (optional)

Without any settings the device uses Ethernet with DHCP. For Wi-Fi, a static
address or the other options below, take the card out and put it back in. A
partition named **PIBOOT** appears. Open `pikvm.txt` on it in a plain-text
editor (on macOS, TextEdit needs *Format → Make Plain Text*), keep the
`FIRST_BOOT=1` line, and add settings below it, one per line:

```sh
FIRST_BOOT=1
WIFI_ESSID='My network'
WIFI_PASSWD='my wi-fi password'
```

| Setting | What it does |
|---|---|
| `WIFI_ESSID`, `WIFI_PASSWD` | Join this Wi-Fi network (WPA2, or open if `WIFI_PASSWD` is empty) |
| `WIFI_REGDOM` | Optional: your country's two-letter code, such as `DE`. Set it if your Wi-Fi uses channel 12 or 13, which some countries allow; channels 1 to 11 work without it |
| `WIFI_HIDDEN=1` | The network does not broadcast its name |
| `WIFI_WPA3=1` or `WIFI_WPA23=1` | WPA3 only, or WPA2/WPA3 mixed |
| `ETH_ADDR`, `ETH_GW`, `ETH_DNS` | Static Ethernet address, e.g. `ETH_ADDR=192.168.1.50/24` (`WIFI_ADDR` and so on for Wi-Fi) |
| `ENABLE_AVAHI=1` | Announce the device on the local network as `blikvm.local` (off by default) |
| `SSH_PORT` | Move SSH off port 22; the firewall follows it |
| `ENABLE_OTG_SERIAL=1` | A serial console on the target computer over the USB cable |

Put values in single quotes if they contain spaces or symbols. The file is
read by `bash`, so a value that itself contains a single quote needs `'\''` in
its place.

**The file is deleted after the first boot**, together with the Wi-Fi password
in it. The settings live on in the system configuration.

Eject the card before removing it.

## 4. First boot

Put the card in the BliKVM, connect Ethernet (unless you set up Wi-Fi), the
HDMI input and the USB cable to the target computer, then power it.

The first boot takes a few minutes. **Do not unplug it during this time.**
It:

- creates the device's own SSH host keys, TLS certificate and machine ID
  (the image ships none, so no two devices share keys)
- grows the storage partition to fill the card
- applies `pikvm.txt`, then deletes it
- reboots once if it set up Wi-Fi or other network settings

## 5. Find the device

- **Front display:** it shows the device's name and addresses. Press the SW2
  button for the next screen, a QR code that opens the web UI on a phone.
- **Router:** look in its list of connected devices (DHCP clients) for
  `blikvm`.
- **`blikvm.local`:** only if you set `ENABLE_AVAHI=1` (step 3). It is off by
  default, as on PiKVM OS.
- **Serial console:** the USB-C power port is also a USB serial console
  (115200 baud). Log in there and run `ip addr`.

## 6. Log in and change the passwords

Open `https://<address>/`. Your browser warns about the certificate: it was
created by the device on its first boot and is not signed by an authority.
This is expected; accept it for this device.

The defaults are PiKVM's:

| Where | User | Password |
|---|---|---|
| Web UI (and VNC, the API) | `admin` | `admin` |
| SSH, serial console | `root` | `root` |
| IPMI | `admin` | `admin` |

**Change them now.** Anyone on your network can log in with these. Over SSH
(`ssh root@<address>`) or in the web UI's terminal (as root: `su -`):

```bash
rw
```

```bash
passwd root
```

```bash
kvmd-htpasswd set admin
```

```bash
ro
```

`rw` and `ro` switch the system between writable and read-only, as on PiKVM
OS; it stays read-only otherwise, which protects the card. If you use IPMI,
change its password in `/etc/kvmd/ipmipasswd` (between `rw` and `ro`) and
restart it with `systemctl restart kvmd-ipmi`.

## Going back to BliCube's firmware

Power off, swap in the original BliCube card, power on. Nothing else on the
board is changed by bravoKVM.

If you no longer have that card, write BliCube's image for the v4 to a card
the same way as in step 2.

## Differences from PiKVM OS

- **Firewall.** Only kvmd's ports are open: SSH, HTTP and HTTPS, VNC (5900),
  IPMI (623/udp), WebRTC media (UDP 20000–40000) and mDNS. Add your own rules
  in `/etc/nftables.d/` (see the README there).
- **Kernel lockdown.** The kernel refuses unsigned modules and raw access to
  kernel memory. Debugfs is off.
- **Updates.** `rw`, `pacman -Syu`, `reboot`, as on PiKVM, but there is no
  `pikvm-update`. Updates come from bravoKVM's repo, which carries PiKVM's
  packages only after they have passed a test on a BliKVM v4, and from Arch
  Linux ARM's mirrors. The kernel updates with them; U-Boot only with a new
  image.
- **Front-panel display.** Network addresses, a QR code for the web UI,
  system and KVM state; SW2 changes the screen, SW1 turns it off. A red bar
  warns while the web UI or `root` password is still the default, and says
  which.
- **Hardware not supported yet:** ATX power and reset control is untested.
