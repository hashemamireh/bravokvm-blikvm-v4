# Kernel patches

Applied in order by `scripts/build-kernel.sh` (`git apply`).

| Patch | Source | Why |
| --- | --- | --- |
| `0001-clk-sunxi-ng-h616-fix-emac-25m-clock` | Armbian / [lore](https://lore.kernel.org/r/20261110-h616-clk-emac-spdif-v1-1-e5e36e8963e4@gmail.com) (acked) | The H616 EPHY 25 MHz clock reports 200 MHz in mainline. Correct upstream fix, but the final Ethernet setup does not use that clock. |
| `0027`–`0030-hilliard-*` | James Hilliard, "h616-pwm" v12 on linux-arm-kernel (Nov 2026), via [USA-RedDragon/blikvm](https://github.com/USA-RedDragon/blikvm) | H616 PWM support in `pwm-sun8i`. It exports each channel's 24 MHz bypass as a clock: `<&pwm 5>` is the AC300 EPHY's input clock. |
| `0040-local-net-phy-acx00-force-mdi-keep-afe-control` | local (this repo) | Adds `x-powers,force-mdi` and `x-powers,keep-afe-control` to the AC300 driver. The BliKVM v4 needs both for a stable 100 Mbps link; see `docs/ethernet.md`. |
| `1004`, `1101`–`1103`, `1201`, `1202`, `1301`, `1303`, `1304` `-pikvm-*` | [pikvm/packages](https://github.com/pikvm/packages/tree/master/packages/linux-rpi-pikvm) `linux-rpi-pikvm` | PiKVM's USB gadget fixes. **1101 is required:** kvmd-otg writes `lun.0/inquiry_string_cdrom`. **1102** presents ISOs too big for CD addressing (over about 2.28 GB, e.g. most Windows and many Linux installers) as a DVD; before it, the kernel cut them off at that size. 1102 and 1103 were rebased onto v7.4-rc5; each says what changed. |

`pending/libreelec-pwm/` is LibreELEC's H616 PWM driver (0712–0715). It was replaced because, through `pwm-clock`, the AC300 link flapped; see `docs/ethernet.md`.

`pending/` also holds PiKVM patches that do not apply to v7.4-rc5 yet and still need porting:

- HID: 1001 (clean report buffer on disable), 1002 (remote wakeup), 1003
- UVC: 1302
- nbd: 1401

kvmd treats the HID ones as optional.
