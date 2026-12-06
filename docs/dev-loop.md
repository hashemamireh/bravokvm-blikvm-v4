# Development loop

The goal: change the kernel or the device tree and test it on the board without touching the microSD card.

## Pieces

| Piece | What it does |
| --- | --- |
| Wi-Fi + SSH | `local/pikvm.txt` (gitignored) is appended to `/boot/pikvm.txt` by `build-image.sh --dev` (never in release images). `kvmd-bootconfig` configures Wi-Fi from it on first boot, then deletes it. `ENABLE_AVAHI=1` makes the board reachable as `blikvm.local`. |
| Dev image | `build-image.sh --dev` builds `bravokvm-blikvm-v4-dev.img.xz`: the release rootfs plus `rootfs/dev-overlay/` (test boot slot without lockdown, key-only SSH), random passwords from `out/credentials.txt` and the files below. The dev loop needs a card written from a dev image. |
| Dev SSH key | `~/.ssh/blikvm-dev` is a dedicated key for this board only. Its public key is in `local/authorized_keys` (gitignored), which `build-image.sh --dev` installs for root. |
| Test boot slot | `extlinux.conf` has `blikvm` (known-good: `/Image`, `/sun50i-h616-blikvm-v4.dtb`) and `test` (`/test/…`) entries. The U-Boot menu waits 3 s. `panic=10` reboots a panicking kernel back into the menu. |
| `scripts/dev-deploy.sh` | Copies the VM's latest `Image` + DTB (and modules with `--modules`) to `/boot/test/`, makes `test` the default and reboots. `--good` switches back; `--promote` makes the test slot the known-good one. |
| Serial console | `scripts/uart-console.py` logs to `firmware-images/uart-logs/console.log`. It reconnects after power cycles and takes exclusive use of the port. Anything written to `~/.cache/blikvm-uart/in` is typed to the board, e.g. `scripts/uart-send '1\n'` picks the known-good menu entry. |
| U-Boot USB disk | At the U-Boot prompt, `ums 0 mmc 0` exposes the microSD as a USB disk on the **OTG** port, the one that normally goes to the target computer. The card can then be rewritten from the Mac without removing it. |
| FEL (last resort) | If the bootloader on the card is ever broken, the H616 boot ROM falls back to FEL. `sunxi-fel` (sunxi-tools) can then load U-Boot over the OTG port. |

## Typical iteration

```sh
# in the build VM
limactl shell builder -- bash "$PWD/scripts/build-kernel.sh"
# on the Mac: push to the test slot and reboot
scripts/dev-deploy.sh             # add --dtb-only for DT-only changes, --modules for driver changes
# then read the boot in firmware-images/uart-logs/console.log
```

If the test kernel hangs without panicking, power-cycle the board. Then choose entry 1 at the menu with `scripts/uart-send '1\n'`.

## Rewriting the whole card over USB

1. Connect the board's OTG port to the Mac.
2. Interrupt autoboot: `scripts/uart-send ' '` during "Hit any key".
3. Start USB disk mode: `scripts/uart-send 'ums 0 mmc 0\n'`.
4. On the Mac, the card appears in `diskutil list`. Write the image as usual, then press Ctrl-C on the console to leave `ums`.
