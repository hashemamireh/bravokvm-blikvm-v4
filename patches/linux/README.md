# Kernel patches

Applied in order by `scripts/build-kernel.sh` (`git apply`).

| Patch | Source | Why |
| --- | --- | --- |
| `0001-clk-sunxi-ng-h616-fix-emac-25m-clock` | Armbian / [lore](https://lore.kernel.org/r/20261110-h616-clk-emac-spdif-v1-1-e5e36e8963e4@gmail.com) (acked) | The H616 EPHY 25 MHz clock reports 200 MHz in mainline. The AC300 EPHY driver needs its real 25 MHz rate. |
| `0012`–`0015-libreelec-*` | [LibreELEC](https://github.com/LibreELEC/LibreELEC.tv/tree/master/projects/Allwinner/patches/linux) 0712–0715 | H616 PWM driver (sun20i driver with H616 support) and the PWM dtsi node. PWM5 on PA12 is the AC300 EPHY's 24 MHz input clock. |
| `1004`, `1101`, `1201`, `1202`, `1301`, `1303`, `1304` `-pikvm-*` | [pikvm/packages](https://github.com/pikvm/packages/tree/master/packages/linux-rpi-pikvm) `linux-rpi-pikvm` | PiKVM's USB gadget fixes. **1101 is required:** kvmd-otg writes `lun.0/inquiry_string_cdrom`. |

`pending/` holds PiKVM patches that do not apply to v7.4-rc5 yet and still need porting:

- HID: 1001 (clean report buffer on disable), 1002 (remote wakeup), 1003
- mass storage: **1102 (DVD mode for large ISOs)**, 1103
- UVC: 1302
- nbd: 1401

kvmd treats the HID ones as optional.
