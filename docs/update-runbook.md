# Update runbook

How to take in upstream changes without breaking a board. Every path ends the
same way: build, put it on the dev card, and run the smoke test.

```bash
scripts/smoke-test.sh <board-address>
```

It must report `0 failed`. Run it with `ETH_WINDOW=300` before a release, to
watch the Ethernet link for five minutes.

## Packages: Arch Linux ARM and kvmd

Arch Linux ARM and PiKVM's repo are rolling, so the image is built from a
fixed snapshot, `rootfs/packages.lock`. Updating means taking a new snapshot
on purpose.

1. **See what PiKVM changed** since the last update, before taking it:
   - kvmd's [releases](https://github.com/pikvm/kvmd/tags) and changelog
   - PiKVM's platform config for USB-HDMI devices, `configs/kvmd/main/v2-hdmiusb-rpi4.yaml` in [kvmd](https://github.com/pikvm/kvmd), against ours in `rootfs/overlay/usr/lib/kvmd/main.yaml`
   - their kernel patches in [`packages/linux-rpi-pikvm`](https://github.com/pikvm/packages/tree/master/packages/linux-rpi-pikvm), against `patches/linux/`. A new gadget patch can mean kvmd now expects a kernel feature we do not have.
2. **Take the snapshot** in the build VM:
   ```bash
   limactl shell builder -- bash "$PWD/scripts/build-rootfs.sh" --refresh
   ```
   It verifies the tarball's signature and PiKVM's repo key (both pinned in `scripts/versions.env`), and writes `~/blikvm-work/out/packages.lock`.
3. **Review the change**, then copy it in:
   ```bash
   limactl copy builder:blikvm-work/out/packages.lock rootfs/packages.lock
   ```
   ```bash
   git diff rootfs/packages.lock
   ```
4. **Rebuild** with the new lock (`build-rootfs.sh`, then `build-image.sh --dev`), flash the dev card, and run the smoke test.
5. **Check the rebrand.** `scripts/rebrand.py` fails the build if a new kvmd names the device PiKVM somewhere it does not know yet. Add the new string, or a `KEEP` pattern if it is about the PiKVM project.
6. **Commit** the new lock with the kvmd version in the message.

## Kernel

Follow the stable point releases of the kernel line we use (`LINUX_REF` in
`scripts/versions.env`).

1. Find the new tag and its commit:
   ```bash
   git ls-remote https://github.com/torvalds/linux.git 'refs/tags/v7.4*^{}'
   ```
   Point releases (v7.4.1, ...) are in the stable tree, `https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git`; set `LINUX_REPO` to it for those.
2. Set `LINUX_REF` and `LINUX_COMMIT`, then fetch and build:
   ```bash
   limactl shell builder -- sh "$PWD/scripts/fetch-sources.sh"
   ```
   ```bash
   limactl shell builder -- sh "$PWD/scripts/build-kernel.sh"
   ```
   `build-kernel.sh` stops at the first patch that no longer applies. Rebase it (each ported patch notes what changed), or drop it if the fix is now upstream. Also check the `kconfig-not-applied` list in `~/blikvm-work/out/`: options from `configs/linux/blikvm-v4.config` that the new kernel no longer has.
3. Try it in the test boot slot, which leaves the working kernel in place:
   ```bash
   scripts/dev-deploy.sh --modules <board-address>
   ```
   If it does not boot, pick entry 1 at the U-Boot menu (`scripts/uart-send '1\n'` within 3 s) or wait for the panic reboot, then `scripts/dev-deploy.sh --good`.
4. Run the smoke test with a long Ethernet window. The AC300 PHY is the most fragile part (`docs/ethernet.md`); a link that changes state is a failure.
5. Promote it to the known-good entry, then commit:
   ```bash
   scripts/dev-deploy.sh --promote <board-address>
   ```

## U-Boot and Trusted Firmware-A

Bump `UBOOT_REF`/`UBOOT_COMMIT` or `TFA_REF`/`TFA_COMMIT` the same way. There
is no test slot for the bootloader: a broken one means writing the card again
from a computer. So build a whole dev image (`build-uboot.sh`, `build-image.sh
--dev`), flash a spare card, and check it boots and passes the smoke test
before replacing the dev card.

## Security updates

- Watch [Arch Linux ARM](https://archlinuxarm.org) news,
  [Arch security advisories](https://security.archlinux.org/), PiKVM's
  [kvmd releases](https://github.com/pikvm/kvmd/releases), and kernel stable
  releases.
- For a fix that matters to bravoKVM (network-facing: nginx, openssh, kvmd,
  openssl, the kernel's network or USB code), take a new package snapshot or
  kernel as above and publish a release.
- Advisories reported to us arrive through GitHub (see `SECURITY.md`).

## Releasing

After any of the above, for a public release:

1. `build-image.sh` (release profile): its built-in check must pass.
2. Flash a blank card with the release image and do the fresh-flash checks
   in `docs/TODO.md` (first boot, unattended boot, Wi-Fi from `pikvm.txt`).
3. `scripts/gather-sources.sh` for the source bundle, and publish it with the
   image, its checksum and the package snapshot.
