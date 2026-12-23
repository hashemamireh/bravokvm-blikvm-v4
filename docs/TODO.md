# TODO: from working prototype to public release

Status on 2026-12-05: a card built from this repo boots, and these work on hardware:

- the web UI
- HDMI capture (MJPEG)
- USB keyboard and mouse
- Ethernet and Wi-Fi

**P0** blocks a public release. **P1** should be in the first release. **P2** can come later. **P3** is deprioritised: nice to have, no plan to do it soon. A **Decision** needs the maintainer's call.

## 1. Hardware and features

- [ ] **P0 Fresh-flash test.** Write the image to a blank card, then do a first boot with no dev shortcuts. Check:
  - Wi-Fi from `pikvm.txt`
  - TLS and SSH host key generation
  - the MSD partition growing to fill the card

  First run 2026-12-05 (release image from 7257f0b-dirty, Ethernet only):
  - **Found and fixed:** the board waited forever at U-Boot's "Enter choice:". The release `extlinux.conf` had a `menu title` line, which turns on the prompt, and `timeout 0` then waits for a key. The line is gone, and the release check now rejects that combination. The image needs a rebuild.
  - **Passed from outside:** web UI (HTTP redirects to HTTPS, login page 200); a new SSH host key (differs from the dev card's); password SSH login offered, as on PiKVM; ports 22/80/443 open, others closed; nothing announced over mDNS.
  - **Passed on the board:** `/etc/bravokvm-build` says release; lockdown `[integrity]`; debugfs absent; PIMSD grown to 25.2 GB on a 32 GB card; `pikvm.txt` consumed and deleted; kvmd, nginx, kvmd-otg, nftables and sshd active, no failed units; changing both passwords as in `docs/flashing.md` step 6 worked.
  - **Not covered yet:** Wi-Fi from `pikvm.txt` (this run used Ethernet only), and the fixed image booting unattended.
  - **Clock:** the TLS certificate's validity starts 2026-11-10, so the clock was not set yet when first boot ran (it was correct later, after network time). Harmless, but see the RTC item.
- [ ] **P3 ATX buttons** (deprioritised 2026-12-05: no ATX PC to test with, and the bench test below was judged not worth the effort for now; ATX stays configured but untested). Test power (PH4) and reset (PI16) against a real PC. Find the power LED (PH10) and HDD LED (PH9) polarity, then set `*_led_inverted` if needed.

  No ATX PC available, so test at the adapter (ATXA-B) header with a meter and scope instead. Pins, top to bottom: LED PWR−, LED PWR+, LED HDD−, LED HDD+, BTN PWR−, BTN PWR+, BTN RST−, BTN RST+. BliCube's ATXA-A board, whose circuit the v4 has on board, puts an optocoupler (four SOP4 parts) on each signal, so the header is isolated from the BliKVM. Per BliCube's table, a high GPIO closes BTN± and a lit LED reads high.
  - **Buttons:** pull BTN PWR+ up to 3.3–5 V through 10 kΩ, BTN PWR− to that supply's ground, and scope BTN PWR+. A press should drop it near 0 V for ~0.5 s (short) or ~5 s (long). Same for reset. A meter in diode or resistance mode (red on +) also works; an opto output conducts one way only.
  - **LEDs:** first read PH10 and PH9 idle on the board. Then feed 5 V through 1 kΩ into LED PWR+ (LED PWR− to ground) and check the web UI's power LED; same for HDD.
- [x] **P0 Mass storage.** Done 2026-12-06: Ubuntu 26.04.1 Desktop (6.5 GB) uploaded through the web UI, served in CD/DVD mode, read back on a Mac with the full 6.5 GB visible and a SHA-256 matching Ubuntu's published sum; a Lenovo M720q booted from it.
  - [x] Boot a target from an ISO.
  - [x] Port PiKVM patch **1102** (DVD mode, needed for large ISOs) and 1103 from `patches/linux/pending/`. Done 2026-12-06: rebased onto v7.4-rc5. On the board, `kvmd-otgmsd` loads a 1 GB and a 3 GB image as CD/DVD, read-only, and ejects them; the kernel no longer cuts images above ~2.28 GB (the CD addressing limit). Verified from a host with the Ubuntu ISO above.
- [x] **P1 Remaining PiKVM gadget patches:** HID 1001–1003 (remote wakeup and others), UVC 1302, nbd 1401.

  Done 2026-12-06: 1001–1003 and 1401 rebased onto v7.4-rc5 and carried; kvmd now sets `wakeup_on_write` and advertises remote wakeup, and `/sys/block/nbd*/disconnect` exists. 1302 (UVC) dropped: it may sleep in the completion handler on v7.4, and only the off-by-default webcam mode uses it. Keyboard input waking a sleeping target: confirmed working 2026-12-06.

- [x] **P1 H.264** (promoted from P2 on 2026-12-06; done 2026-12-15). It brings lower bandwidth (MJPEG at 1080p is roughly 10–50 Mbps), PiKVM's WebRTC video mode, and HDMI audio, which kvmd only carries alongside H.264. The MS2131 outputs only MJPEG and YUYV, so the H616's video engine has to encode. Options weighed (in the H.264 session, 2026-12-06):
  - **Software encoding on the CPU:** ruled out (four A53 cores; ustreamer cannot encode in software).
  - **Mainline Cedrus encoding:** ruled out for now: decode only, encoder work has no timeline.
  - **Allwinner's closed Cedar libraries:** acceptable in principle (not everything has to be open), but no shortcut: they need Allwinner's out-of-tree `cedar_ve` kernel driver ported to v7.4, glue to feed ustreamer, and that driver lets userspace give the engine raw memory addresses without the IOMMU, so it can read and write any memory. BliCube's closed 3.x firmware is the only H.264 the v4 has ever had (no open BliKVM release did it; see `docs/h264.md`).
  - **Plan: RedDragon's open driver plus a standard V4L2 encoder interface.** USA-RedDragon/blikvm's `sun50i-ve` kernel patches (0012–0025; the encoder, about 1,400 lines, from woffko/Hardened-BliKVM; GPL-2.0-only) decode MJPEG and encode H.264 on the video engine, and only the driver chooses register values and addresses. We wrap it as a V4L2 memory-to-memory device (MJPEG in, H.264 out), like the Raspberry Pi's codec, so ustreamer, Janus and kvmd's WebRTC work unchanged. Steps:
    1. ~~Review the patches~~: done 2026-12-14, see `docs/h264.md`. GPL-2.0-only throughout; the engine is behind the IOMMU (which our kernel must enable); the patches apply to v7.4. Found: ustreamer decodes MJPEG on the CPU before encoding, so our V4L2 device takes MJPEG in, and ustreamer needs a small patch; the V4L2 layer must also write H.264 headers and do rate control.
    2. ~~Import them and check the engine on the board~~: done 2026-12-15, see `docs/h264.md` "Step 2 results". IOMMU on and required; 1080p JPEG decode 13 ms + H.264 encode 7 ms on the engine (about 47 fps), about 5% of one CPU core; every frame decodes in ffmpeg, CAVLC and CABAC. Found: the first MJPEG frame after capture starts is always broken (retry the key frame), and the SPS must mark full range.
    3. ~~Benchmark against BliCube's encoder~~: skipped 2026-12-15 (the step 2 numbers were good enough).
    4. ~~Write the V4L2 M2M layer~~: done 2026-12-15, patches 0127-0128 (`/dev/video11`, MJPEG in, H.264 out, headers and rate control in the kernel); `v4l2-compliance` 47/48 (the one failure follows from MJPEG input). Patched ustreamer (`packages/ustreamer`, 6.67-1.1) sends it the MJPEG frames; through ustreamer about 25 fps at 1080p, 4 Mbps, every frame decodes. kvmd config, Janus and kvmd-media enabled. See `docs/h264.md`.
    5. ~~WebRTC video and HDMI audio in a browser~~: done 2026-12-15 (quality as MJPEG or better, latency about the same). **Left:** offer the ustreamer patch upstream to PiKVM.
  - The first release can ship with MJPEG regardless.
- [x] **P1 HDMI audio.** Does the MS2131 expose a UAC device, and does kvmd's audio path work? Needs `SND_USB_AUDIO`. Done 2026-12-15: Janus captures `hw:Video,0` at 48 kHz (`rootfs/overlay/etc/kvmd/janus/janus.plugin.ustreamer.jcfg`); heard in a browser over WebRTC. A Mac target may need a reboot before its HDMI audio works (see `docs/h264.md`).

  Findings 2026-12-06: the MS2131 has a USB audio interface, and `snd-usb-audio` binds it (ALSA card "USB2 Video"). But kvmd carries audio only over WebRTC (Janus), which needs the H.264 stream; with MJPEG only there is no audio path. So this waits on **P1 H.264** above. When that lands: point Janus's `acap` at `hw:Video,0` instead of the tc358743 default.

- [x] **P1 Board checks:** all done (the last on 2026-12-15).
  - [x] **RTC** (deferred 2026-12-06: a backup cell of the right size is on order): PCF8563 keeps time across power-off, and `hwclock` works. Seen 2026-12-06: after a reboot the clock starts at 2026-11-10 14:40 (a fallback) until network time syncs, First-boot TLS certificates and SSH keys get that date. Likely cause: the coin-cell holder is empty, so the RTC loses time whenever power is removed. To test, fit a cell, let network time set the clock, power off, and check the time at the next boot before the network is up (also check `CONFIG_RTC_HCTOSYS` and which device is `rtc0`).

    Done 2026-12-15: the cause was not only the missing cell. `rtc0`, which sets the system clock at boot and is updated from NTP, was the SoC's own RTC (`sun6i-rtc`), which is not on the cell; the PCF8563 was `rtc1`. A DT alias now makes the PCF8563 `rtc0` (the SoC RTC stays enabled: it is also the 32 kHz clock source). With a cell fitted, it kept time to within 1 s across several minutes without power.
  - [x] **LEDs:** they work. Done 2026-12-15: PC13 is the blue heartbeat LED inside, PI5 the green LED on the front (active low), now lit while kvmd runs (`bravokvm-status-led.service`). The other LEDs (green and red inside, red on the front) are power indicators, not on a GPIO. DT colours corrected.
  - [x] **Front-panel buttons** ("page" PI2, "backlight" PI1): both read as GPIO inputs, with the polarity and any debouncing they need, so the LCD daemon or other features can use them. Done 2026-12-15: SW1 = PI1 (line 257), SW2 = PI2 (line 258); pulled down on the board, high while pressed, no bounce seen.
  - [x] **CPU:** DVFS scales. Done 2026-12-06: the H616 cpufreq driver is now built in (as a module nothing loaded it); 480–1320 MHz, `schedutil`, the CPU rail moves 1.02–1.10 V.
  - [x] **Thermal:** readings look sane (about 41 °C idle, 54 °C at full load on four cores). The DTS now maps the CPU zone's 70 °C trip to cpufreq cooling; the H616 dtsi had trips but no cooling map.
  - [x] **Watchdog:** active and fed by systemd: `RuntimeWatchdogSec=15s` (`etc/systemd/system.conf.d/watchdog.conf`); sunxi-wdt's maximum is 16 s.
- [x] **P1 kvmd health noise.** kvmd runs the Raspberry Pi-only `vcgencmd` every few seconds and logs an error each time. Set the platform or health config so it doesn't.

  Done 2026-12-06: `kvmd.info.hw.vcgencmd_cmd` points at `/usr/lib/blikvm/throttled`, which prints vcgencmd's format from cpufreq and thermal state. No more errors (was one every 5 s).

- [x] **P1 Bluetooth.** Disable it (the default for a KVM), or add `rtl_bt/rtl8723ds_fw`. Today it is half-initialised.

  Done 2026-12-06: decided to disable it. UART1 is `disabled` in the DTS; no Bluetooth driver loads.

- [x] **P1 Front-panel LCD** (ST7789 240×240 on SPI1 via spidev; DC PI3, RST PI6, backlight PI4; buttons PI1/PI2). BliCube's daemon is closed, so this is a small daemon of our own. The page button cycles through screens. Candidate contents:
  - hostname and IP addresses (Ethernet and Wi-Fi), link state
  - a QR code for `https://<ip>/` to open the UI on a phone
  - uptime
  - CPU load and temperature
  - memory use
  - network throughput
  - a warning while the default passwords are still set (see §3)
  - more to be added

  Alternatively, a kernel `panel-mipi-dbi` / `st7789v` DRM driver with a console on it.

  Done 2026-12-15: `/usr/lib/blikvm/lcd` (Python, Pillow) run by `bravokvm-lcd.service` as its own user `bravokvm-lcd` (groups spi, gpio, kvmd, kvmd-selfauth, like PiKVM's kvmd-oled). Screens: network (hostname, eth0/wlan0 state and address), QR code for `https://<ip>/`, system (uptime, CPU, temperature, memory, eth0 traffic), KVM (video, who is watching: WebRTC / MJPEG / VNC, target USB, keyboard and mouse). SW2 changes the screen, SW1 toggles the backlight. A red bar warns while the web UI password is admin/admin or root's is root/root (a copy of `/etc/kvmd/htpasswd` through `LoadCredential=`; `bravokvm-lcd-htpasswd.path` restarts the display when a password changes). The panel is mounted turned 90°, so the image is counter-rotated in software; it needs display inversion. About 1% of one core. A WebRTC viewer stays listed for up to ~10 s after leaving (ustreamer's sink client timeout).
- [ ] **P2 Open questions from PLAN.md:**
  - [ ] Is there SPI NOR flash on SPI0?
  - [ ] Is the chip an H616 or an H618?

## 2. Security hardening

Compared with stock PiKVM OS: the same kvmd, nginx and auth stack, read-only root, per-device TLS key and default credentials (§3).

- **Kept from PiKVM:** no `alarm` user.
- **Added:** `STRICT_DEVMEM`.
- **Not hardened yet:**
  - **Firewall:** none.
  - **LLMNR:** open on 5355.
  - **mDNS:** on in dev builds; PiKVM's default is off (`ENABLE_AVAHI=1` turns it on).
  - **Kernel:** `DEBUG_FS=y`, no module signing, no lockdown.
  - **Versions:** kernel and U-Boot are release candidates.

- [x] **P0 Release vs dev builds.** A release image must not contain:
  - the dev SSH key
  - the `test` boot slot
  - `local/pikvm.txt` (Wi-Fi credentials)
  - debugfs

  Add a `RELEASE=1` switch to the build scripts that enforces this.

  Done 2026-12-05: `build-image.sh` builds release by default and dev with `--dev`. A release image is mounted and checked after assembly, and the build fails on any dev piece. A planted SSH key was caught.

- [x] **P0 Network exposure.**
  - **Firewall (nftables):** default-deny inbound except 22, 80 (redirect only) and 443. Optionally deny egress except DHCP, DNS and NTP, as `PLAN.md` intends.
  - **LLMNR:** disable it.
  - **mDNS:** keep avahi off by default, as on PiKVM.

  Check what PiKVM ships for each of these first, and keep its behaviour unless there is a clear reason not to.

  Done 2026-12-05: nftables inbound allow-list (kvmd's ports, including its optional services; the SSH port follows sshd's config), LLMNR and mDNS off in resolved, avahi off unless `ENABLE_AVAHI=1`. Verified on hardware: a listener on port 9999 was unreachable. Egress filtering is not done (outbound open, as on PiKVM).

- [x] **P0 Kernel.**
  - Drop `DEBUG_FS`; keep it in a dev config fragment.
  - Turn on `MODULE_SIG_FORCE` with an ephemeral per-build key: kernel autogenerated, private key discarded. This conflicts with bit-for-bit reproducible builds, so see §4.
  - Add `SECURITY_LOCKDOWN_LSM` in integrity mode.

  Done 2026-12-05: `MODULE_SIG_ALL` (SHA-512) plus the lockdown LSM. Release images boot with `lockdown=integrity debugfs=off`; dev images boot without them. Verified on hardware: lockdown `[integrity]`, signed modules load, kvmd, OTG, Ethernet and the firewall all work. The signing key is generated in the VM's kernel build tree (`certs/signing_key.pem`) and never shipped. An ephemeral per-release key is still open, see §4.

- [x] **P1 Web terminal.** `kvmd-webterm` gives a shell in the browser. Decide whether it is on by default.

  Decided 2026-12-06: on by default, as on PiKVM. `docs/securing.md` says how to turn it off.

- [x] **P1 Docs:** 2FA (`kvmd-totp`), using your own TLS certificate, and changing passwords.

  Done 2026-12-06: `docs/securing.md` (passwords, TOTP, SSH keys, own TLS certificate, what is reachable).

- [x] **P1 `SECURITY.md`:** how to report vulnerabilities, and what is in scope.

  Done 2026-12-06: reports through GitHub private vulnerability reporting. Enabled on GitHub 2026-12-06.

- [ ] **P2 Review the build's supply chain.** Verify that every downloaded artifact is pinned by hash; see §4.
- **Non-goal:** H616 secure boot (eFuse ROTPK). Burning the eFuses is irreversible, and anyone with physical access can swap the card anyway.

## 3. First boot for other people

- [x] **P0 Credentials: do what PiKVM OS does**, so PiKVM's documentation applies unchanged. Decided 2026-12-05. What PiKVM does (`pikvm/os`, `stages/arch/pikvm/Dockerfile.part` and `Makefile`):
  - **Linux:** `root` / `root`; sshd gets `PermitRootLogin yes`, and password login stays on (Arch default).
  - **Web UI:** `admin` / `admin` (`kvmd-htpasswd set --read-stdin admin`).
  - **IPMI:** `admin` / `admin` in `/etc/kvmd/ipmipasswd`.
  - **Build-time overrides:** `ROOT_PASSWD`, `WEBUI_ADMIN_PASSWD` and `IPMI_ADMIN_PASSWD` (Makefile `?=`).
  - **First boot:** no forced change. The docs say to change both with `rw`, `passwd root`, `kvmd-htpasswd set admin`, `ro`.
  - **`pikvm.txt`:** the shipped image has `FIRST_BOOT=1`. `kvmd-bootconfig` handles network, Wi-Fi, `SSH_PORT`, `ENABLE_AVAHI` and `ENABLE_OTG_SERIAL`, but not passwords or SSH keys. `/boot/pikvm-scripts.d/` runs extra first-boot scripts.

  To change:
  - **Release builds:** switch `build-rootfs.sh` to these defaults. Keep the random passwords and `AUTHORIZED_KEYS` as opt-in build overrides, like PiKVM's `make ROOT_PASSWD=…`.
  - **SSH overlay:** drop the key-only sshd override from the release overlay.
  - **Warnings:** optionally warn on the LCD and the console while a default password is still set. This is a warning only, not a forced change. Done on the LCD for the web UI and, since 2026-12-23, `root` (`/usr/lib/blikvm/default-root-password`, run as root when the display starts); not on the console.

  Done 2026-12-05 in `build-rootfs.sh` (PiKVM defaults with the same overrides) and `build-image.sh --dev` (random passwords and key-only SSH for dev). Not yet booted from a fresh card: see the fresh-flash test.

- [x] **P0 Flashing guide:**
  - how to write the image
  - what to put in `pikvm.txt`
  - how to find the device (DHCP or LCD)
  - **how to go back to vendor firmware:** keep the original card

  Done 2026-12-06: `docs/flashing.md`. Used for the fresh-flash test; the password-change steps worked as written. Update it for the bravoKVM rename and once the LCD shows the address.


## 4. Reproducibility and version pinning

Arch Linux ARM and the PiKVM repo are rolling, and neither keeps an archive of old package versions. So today the same commit builds a different image every day. **Pinning is needed.**

- [x] **P0 Snapshot packages per release.**
  - `build-rootfs.sh` installs from a local snapshot repo: the existing package cache plus `repo-add`.
  - Write a manifest listing name, version and sha256 for every package.
  - Publish the snapshot with the release; it is needed for the GPL source offer anyway, see §5.
  - A `--refresh` mode pulls current packages and updates the manifest on purpose.

  Done 2026-12-05: `rootfs/packages.lock` pins the tarball sha256 plus every package version and sha256. `build-rootfs.sh` installs exactly that set from `~/blikvm-work/pkgcache` and verifies the result; `--refresh` makes a new lock. Still open: publishing the package files and tarball with each release, since today they exist only in the VM's store.

- [x] **P1 Pin sources by commit and hash.** `versions.env` should pin commit hashes as well as tags for TF-A, U-Boot and Linux, plus the ALARM tarball sha256.

  Done 2026-12-06: `TFA_COMMIT`, `UBOOT_COMMIT`, `LINUX_COMMIT` in `versions.env`; `fetch-sources.sh` refuses a tree at any other commit. The ALARM tarball's sha256 was already pinned in `packages.lock`.

- [ ] **P1 Move off release candidates.** Use a Linux LTS (or stable) release and a U-Boot release once our patches apply.

  Linux: moved to v7.4 on 2026-12-22 (it was v7.4-rc5; 7.4 is the first release with our Ethernet). Patch 0031, the EPHY's TX trim, is in it and dropped; the other patches apply unchanged. Next: its stable point releases.

  Still open: U-Boot 2027.01, due early January (we build rc3). Bump it when released, following `docs/update-runbook.md`. From 2026-12-19 the nightly workflow opens an issue when Linux 7.4, U-Boot 2027.01 (or any newer release, TF-A's too) is out.

- [ ] **P2 Bit-for-bit reproducibility.** Set `SOURCE_DATE_EPOCH`, and fix the KBUILD user, host and timestamp. Decide how this fits with module signing: a published signing key, or reproducible except for the signatures.

## 5. Licensing and legal

Not legal advice: verify before release.

- [x] **P0 Choose and add a LICENSE.** Decided 2026-12-05:
  - **AGPL-3.0-or-later** for the repo's own work: scripts, overlay, docs and future daemons. The full text is in `LICENSE`.
  - **What it adds over GPL-3.0:** full coverage for any network-facing code of ours (a status page, an API, a setup page).
  - **What it doesn't reach:** it cannot reach kvmd (PiKVM's GPL-3.0), and how far section 13 extends to on-device config read by kvmd is untested.
- [x] **P0 Mark the exceptions per file**, with SPDX headers or REUSE (`REUSE.toml`), and check with `reuse lint`:
  - `dts/*.dts`: **GPL-2.0-or-later** only (decided 2026-12-05). MIT can be granted on request. Nothing on our path (U-Boot, TF-A, Armbian) needs a permissive device tree.
  - `patches/linux/*`: GPL-2.0, as part of the kernel, including our own 0040. They cannot be relicensed.
  - `reference/vendor-v3.1.0/*`: decompiled from BliCube's GPL-2.0 kernel and U-Boot.
  - `packages/kvmd-platform-blikvm-v4/files/usr/lib/kvmd/main.yaml`: derived from PiKVM's GPL-3.0 config. It stays GPL-3.0-or-later, which combines with AGPL-3.0 (section 13 of each).
  - `configs/u-boot/*`: GPL-2.0-or-later, like U-Boot. `configs/linux/*`: GPL-2.0, like the kernel.

  Done 2026-12-05: `REUSE.toml` and `LICENSES/`; `reuse lint` passes (REUSE 3.3). The copyright holder is written as "bravoKVM contributors" (renamed from "blikvm-v4-open contributors" 2026-12-06).

- [ ] **P0 GPL source obligations for the images we publish.** Distributing the `.img` means distributing GPL and LGPL binaries: kernel, U-Boot, kvmd, GNU userland and others. We must provide the matching source ourselves; pointing at Arch is not enough. That means a source bundle published next to each release:
  - every source package for the pinned package versions
  - kernel, U-Boot and TF-A source with our patches and `.config`

  The same obligation BliCube is not meeting.

  Mostly done 2026-12-05: `scripts/gather-sources.sh` (with `scripts/srcpkg.sh`). It finds the recipe for all 308 package bases at their exact versions (263 Arch, 30 Arch Linux ARM, 15 PiKVM), then builds each package's complete source: recipe, upstream tarballs and patches, and git/hg sources as trees at the pinned revision without history (decided: history is not needed). Submodules are filled in at the commit their parent pins. Every download is checked against the recipe's checksums. Result: 2.3 GB (2.1 GB packages, 208 MB firmware), 307 of 308 packages; all archives pass `xz -t`. Remaining:
  - **gdbm** (GPL-3.0): its git server has been down since 2026-12-05. While it is, `srcpkg.sh` takes GNU's release tarball of the same version, which the recipe also lists (2026-12-23).
  - **Checksum notes** (`packages/CHECKSUM-NOTES.txt`): nss (Mercurial archive format differs by hg version; changeset id recorded) and python-markupsafe (upstream's `3.0.4` tag no longer matches Arch's checksum; BSD-licensed, so no GPL obligation).
  - **linux-firmware** (649 MB) is left out (2026-12-23): we ship only Realtek's files, under a redistribution licence that requires no source.
  - **Publishing:** the publish workflow gathers the source and attaches it to each release (2026-12-23). Close this item when the first release has it.

- [x] **P0 Firmware blobs.** The RTL8723DS Wi-Fi and BT firmware and `regulatory.db` are redistributable under their own licences. Ship their licence texts, which `/usr/share/licenses` already does. Remove the unused firmware: `rtw89`, `rtl_nic`, `rtlwifi`.

  Done 2026-12-05: pacman `NoExtract` keeps only `rtw88/rtw8723d*` and `rtl_bt/rtl8723d*` (108 KB of firmware in total). It survives package updates.

- [x] **P0 Trademarks: confirm we infringe neither before publishing.**
  - "BliKVM" belongs to BliCube, and "PiKVM" (name and logo, which appear in the kvmd UI) to PiKVM.
  - Check both trademark policies.
  - Choose a project name that doesn't use either mark as our brand.
  - Use descriptive wording only ("for the BliKVM v4", "runs PiKVM's kvmd"), and add a "not affiliated with or endorsed by" notice.
  - Decide whether the PiKVM branding in the web UI may ship as-is or needs PiKVM's permission.

  Research 2026-12-05 (not legal advice):
  - **PiKVM:** registered. pikvm.org writes "PiKVM®", and a US filing by PIKVM LTD exists (serial 97178062, filed 2021-12-17, covering circuit boards at least; the full goods list was not readable). PiKVM publishes **no trademark or name-use policy** (pikvm.org, docs.pikvm.org, the FAQ and the GitHub README have none). So there is no explicit permission to lean on.
  - **BliKVM / BliCube:** no registration found in the US records searched, and no policy on their GitHub. BliCube's own v4 firmware runs its own web server, not kvmd, so it is no precedent for PiKVM branding.
  - **Decided 2026-12-05:** we will not ask PiKVM. BliKVM in names is acceptable (unregistered, and a port helps their hardware). **Name chosen 2026-12-06: bravoKVM**, repo `bravokvm-blikvm-v4`; a web search found no existing project or product of that name. Logo chosen 2026-12-06: **Morse B** (a monitor showing `-...`), in `branding/`.

  Done 2026-12-06: `scripts/rebrand.py`, run by `build-rootfs.sh`, replaces the web UI's logo, icons, titles and device-name messages, the credits line ("bravoKVM | Powered by PiKVM's kvmd"), the `rw`/`ro` banners, the TLS certificate subject and the mDNS name and description. It marks each changed file (GPL-3.0 §5a). `main.yaml` sets the USB names ("bravoKVM Composite Device", "bravoKVM Optical Drive"). Tried on the dev card. Kept on purpose: docs.pikvm.org links, PiKVM's credits and donation text, PiKVM Switch, `_pikvm._tcp`. Still to do:
  - Done 2026-12-06: renamed to `bravokvm-blikvm-v4` (folder, image files `bravokvm-blikvm-v4[-dev].img.xz`, `/etc/bravokvm-build`, copyright holder "bravoKVM contributors"); README has the logo, the tagline and a Trademarks section ("not affiliated with or endorsed by"); the web UI credit reads "bravoKVM | a port of PiKVM's kvmd for the BliKVM v4". Published as a new repo, github.com/hashemamireh/bravokvm-blikvm-v4, which `scripts/rebrand.py` links to.
  - The old repo `blikvm-v4-open`, whose name used BliCube's mark, was deleted from GitHub (2026-12-19).
  - Kept as descriptive uses: the hostname `blikvm`, "BliKVM v4" for the board.
  - Since 2026-12-15 a pacman hook of `kvmd-platform-blikvm-v4` reruns `rebrand.py` after kvmd and pikvm-os-ro updates, so updates keep the branding.
- [x] **P1 Patch 0040.** Give it a real author, `From:`, and `Signed-off-by` before sending it upstream.

  Done 2026-12-06: `From:` and `Signed-off-by:` Hashem Amireh.

## 6. Maintenance

- [x] **P1 Ship our parts as pacman packages in our own signed repo.** For example:
  - `linux-blikvm-v4` (Image, DTB, modules)
  - `uboot-blikvm-v4`
  - `kvmd-platform-blikvm-v4` (main.yaml, udev rules, overlay files)

  Users then update the way PiKVM users do: `rw; pacman -Syu; ro`. Re-flashing is then needed only for partition-layout changes.

  Decided 2026-12-06: the repo is hosted on **GitHub Releases** (pacman reads a release's assets as a repo: the database and the packages). Packages and the database are signed with a **project key** whose signing subkey is a GitHub Actions secret (`PACKAGES_SIGNING_KEY`, with `PACKAGES_SIGNING_KEY_PASSPHRASE`); the certify-only primary key stays offline with the maintainer. The public key goes in the repo and into the image's pacman keyring, pinned by fingerprint in `versions.env`.

  Key created 2026-12-14 and built into the image the same day (`BRAVOKVM_KEY_FPR`; `build-rootfs.sh` imports and trusts it, the release check fails without it): "bravoKVM packages", primary `294B22283CAC56F1666F809B871928224C8485AA` (certify only, kept offline), signing subkey `43B978F73D6BA2F73632A4AD42B6D4B199560C83` (expires 2028-12-14; extend it from the primary before then; the nightly workflow opens an issue 90 days ahead). Both secrets are set on GitHub.

  Done 2026-12-15 (`docs/update-runbook.md`, "How updates reach devices"):
  - **Packages:** `linux-blikvm-v4` (Image, DTB, signed modules, `extlinux.conf`) and `kvmd-platform-blikvm-v4` (everything of ours that was in `rootfs/overlay/`), next to `ustreamer`. Versions count the commits that changed them, so every committed change is a newer package. `rootfs/overlay/` keeps only our versions of other packages' configuration.
  - **Repo:** `[bravokvm]`, the assets of the GitHub release `packages`, replaces `[pikvm]` in the image's `pacman.conf` (`SigLevel = Required`). `build-repo.sh` stages it, `repo-index.sh` signs and indexes it, `repo-publish.sh` uploads it. GitHub renames asset names with `:` or `+`, so files carry the same safe name everywhere (`asset_name`).
  - **Found on the way:** the image build had been losing our Janus audio config (kvmd's package install replaced it; only the dev board's hand-edited copy had it). The overlay is now laid after the packages, and the release check and smoke test check it. Also, a kvmd update would have brought PiKVM's branding back: the platform package's pacman hook reruns `rebrand.py` after kvmd and pikvm-os-ro updates.
  - **Not packaged:** U-Boot. Writing the bootloader is the one update that can leave a board unbootable, and it rarely changes; a new image covers it.
  - **First publish** 2026-12-23, to the GitHub release `packages`. Changed the same day, before any image was released: the repo moved to GitHub Pages (`repo-site.sh` replaces `repo-publish.sh`), and the publish workflow makes one versioned release with the image and its source code. Delete the old `packages` release once no device uses it.
- [x] **P2 Keyring package.** Devices hold our public key as it was when their image was built. Extending the signing subkey's expiry (2028-12-14), or replacing it, only reaches devices that get the new public key, so ship it as a package (`bravokvm-keyring`, like `archlinuxarm-keyring`: `/usr/share/pacman/keyrings/` and `pacman-key --populate`) well before then.

  Done 2026-12-20: `packages/bravokvm-keyring` (key from `keys/`, checked against `BRAVOKVM_KEY_FPR`; version from commits to `keys/`), a dependency of `kvmd-platform-blikvm-v4`, so devices get it with an ordinary update. Images get the key only through it now; `build-rootfs.sh`, the release check and the smoke test check that pacman trusts it. A device that misses a key change can replace the key by hand (`docs/securing.md`).

  **Found and fixed** 2026-12-23, before the first release: every image contained the private key `pacman-key --init` made during the build. pacman trusts what it signs, so anyone with the image could have signed packages for every device. The build now deletes it, and the hook in `bravokvm-keyring` has each device create its own before a keyring update needs it. The release check and the smoke test look for a shared key.
- [x] **P1 Gate kvmd updates.** Mirror PiKVM's packages into our repo only after a hardware smoke test, so a kvmd that needs an unported kernel patch never reaches users.

  Done 2026-12-15: the repo carries PiKVM's packages at the versions `rootfs/packages.lock` pins, with PiKVM's signatures, and devices no longer use PiKVM's repo. A new lock comes from the nightly build as a pull request; the image of that build is tested on a board before merging, and the publish workflow publishes only a build run that was tested. Arch Linux ARM's packages stay live, as on PiKVM; a Python bump there that PiKVM's packages need a rebuild for would show up as a failed nightly build.
- [x] **P1 Smoke test script, run over SSH:**
  - all services active, with no restarts
  - `/api/info` OK
  - streamer delivers frames
  - HID gadget present
  - MSD present
  - eth0 stable

  Done 2026-12-06: `scripts/smoke-test.sh <host>`; also checks failed units, restarts, lockdown, firewall, clock, cpufreq, watchdog and throttling. Passes on the dev card.

- [x] **P1 CI.** Build everything on arm64 runners on each push. A nightly build against the latest PiKVM and ALARM packages catches breakage early. GitHub's free arm64 runners (`ubuntu-24.04-arm`) serve public repos; Actions is on by default, and workflows ask for `contents: write` themselves to publish releases.

  Done 2026-12-15, not yet run on GitHub: `build.yml` (each push and pull request: everything, from the pinned lock, with the image and the staged repo as artifacts), `nightly.yml` (the same with that day's packages; proposes the new lock when a PiKVM package changed), `publish.yml` (by hand: signs and publishes a tested build run's packages, in an archlinux container for `repo-add`). `scripts/ci-build.sh` is the sequence; `scripts/snapshot.sh` keeps each lock's files in a `snapshot-<id>` release, since Arch Linux ARM drops old packages. Actions are pinned by commit. The module signing key is now made fresh by each CI kernel build (§4's ephemeral key).

  Changed 2026-12-23: each change is built once, on `testing`; pull requests from our own branches get `scripts/lint.sh` instead of a build, and the nightly workflow builds only when PiKVM has new packages, and on Sundays.
- [x] **P1 Update runbook:**
  - **kvmd:**
    - Diff PiKVM's platform configs (`v2-hdmiusb-rpi4.yaml`) and `linux-rpi-pikvm` patches since the last sync.
    - Port the changes, then run the smoke test.
  - **Kernel:**
    - Follow stable point releases on the chosen LTS.
    - Rebase patches; `build-kernel.sh` already fails on patches that no longer apply.
    - Rerun the smoke test, including Ethernet stability.
  - **Security:**
    - Watch Arch ARM and PiKVM advisories.
    - Ship a release with refreshed snapshots.

  Done 2026-12-06: `docs/update-runbook.md`.

- [ ] **P2 Upstream to shrink the patch stack:**
  - AC300 MDI-X and AFE findings, plus patch 0040 or a better fix, to the acx00 driver's author
  - the board DTS to mainline
  - follow Hilliard's PWM series until it merges
  - 0001 (CCU 25 MHz) is already acked upstream

## 7. Repository and docs cleanup

- [x] **P1 README:** split it into a user section (what it is, status, flash, first boot, update) and a developer section (build, dev loop).

  Done 2026-12-06: "Using bravoKVM" and "For developers" sections. Rewritten 2026-12-22 for users only: what works and what is untested, install, update, build. The developer half is now `docs/development.md`.

- [x] **P1 `docs/ethernet.md`:** move the long history to an appendix, and keep the resolution and the open questions.

  Done 2026-12-06: history moved to an appendix.

- [x] **P1 `hardware.md` and the DTS:** drop the "UNVERIFIED" markers as items are verified.

  Done 2026-12-06: the pin table says what works; ATX stays unverified (P3).

- [x] **P1 Remove dead files:**
  - `patches/linux/pending/libreelec-pwm/`
  - `0001` if we decide not to carry it
  - stale comments in the DTS ("Tried and failed"), which belong in the docs

  Done 2026-12-06: `pending/libreelec-pwm/` removed (git history keeps it) and the DTS comment trimmed. Kept 0001: it is acked upstream and harmless, and drops out once it is merged.

- [ ] **P2 Contributor docs:** `CONTRIBUTING.md`, plus a release checklist (release build with `build-image.sh`, source bundle, checksums, signatures).
