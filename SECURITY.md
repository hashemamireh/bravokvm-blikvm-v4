# Security policy

## Reporting a vulnerability

Report vulnerabilities privately through GitHub: on this repository's
**Security** tab, choose **Report a vulnerability**
([private advisory](https://github.com/hashemamireh/bravokvm-blikvm-v4/security/advisories/new)).
Please do not open a public issue for a security problem.

Include what you found, how to reproduce it, the image version
(`cat /etc/bravokvm-build` on the device), and what an attacker could do with it.
We aim to reply within a week. Fixes ship in a new image release, and the
advisory is published once a fixed image is out.

## Scope

In scope: what this repository builds and changes.

- the image's configuration: firewall, SSH and credential defaults, the release
  versus dev build split, kernel hardening, first-boot behaviour
- our kernel patches, device tree and kernel configuration
- our scripts and overlay files (`scripts/`, `rootfs/`)
- the build itself: pinned packages, checksums, the source bundle

Report these upstream instead; we will pick up their fixes:

- **kvmd and its web UI:** [PiKVM](https://github.com/pikvm/kvmd)
- **Linux, U-Boot, Trusted Firmware-A:** their own security contacts
- **Arch Linux ARM packages:** [Arch Linux ARM](https://archlinuxarm.org)

If you are not sure which applies, report it here.

## Known and accepted

- **Default credentials.** Like PiKVM OS, images ship with `root`/`root` and
  web `admin`/`admin`, documented in `docs/flashing.md` with how to change
  them. This keeps PiKVM's documentation valid; change them on first login.
- **Self-signed TLS certificate,** generated on the device at first boot. Use
  your own certificate for anything beyond a trusted network.
- **The device is meant for trusted networks.** Do not expose its web UI or
  SSH directly to the internet.
