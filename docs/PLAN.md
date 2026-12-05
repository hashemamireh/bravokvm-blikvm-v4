# Build plan: open firmware for the BliKVM v4

## Goal and trust model

The goal is a firmware image for the BliKVM v4 where every piece running on the device is built from public source by us, and updates are signed with our own keys.

- **No vendor binaries in the final image.** The vendor bootloader may be used temporarily during bring-up and is checksum-verified from the official release.
- **No outbound network traffic by default** beyond what we choose (NTP at most).
- **The device is reached only through our own VPN.**

## Architecture

| Layer | Choice | Why |
| --- | --- | --- |
| Bootloader | Mainline U-Boot (v2027.01), `MACH_SUN50I_H616`, DDR3, AXP313 | H616 DRAM init and AXP313 are upstream. We need a board defconfig (see below). |
| Kernel | Mainline Linux **v7.4** + our `dts/sun50i-h616-blikvm-v4.dts` | v7.4 adds H616 EMAC1 and the AC200/AC300 EPHY driver. Everything else (H616, AXP313A, MUSB gadget, UVC, rtw88_8723ds, PCF8563) is already mainline. |
| Root filesystem | Arch Linux ARM (aarch64) + PiKVM's `rpi4-aarch64` package repo | Gives the **current** kvmd/ustreamer/web UI as PiKVM ships them. kvmd itself is arch-independent Python. Alternative: Debian + kvmd built from source. |
| KVM software | PiKVM kvmd with a custom platform config (modelled on `v2-hdmiusb`, the USB-capture-dongle variant) | Video: ustreamer reads **MJPEG straight from the MS2131** (`--encoder=HW`, no re-encoding). HID and mass storage go through USB0 gadget. ATX uses kvmd's GPIO driver on `gpiochip0`. |
| Video encoding | MJPEG only in phase 1 | Mainline has no H.264 *encoder* for H616 (Cedrus decodes only). Hardware H.264 needs the out-of-tree Cedar driver plus Allwinner's closed libraries, so it stays an explicit opt-in. |
| Updates | Phase 1: reflash the card. Later: RAUC A/B with **our** signing key. | |

## U-Boot board config (`configs/u-boot/blikvm_v4_defconfig`)

Start from `orangepi_zero2_defconfig`: H616 with DDR3-1333 and the DRAM tuning values below.

Changes:

- `CONFIG_DEFAULT_DEVICE_TREE="allwinner/sun50i-h616-blikvm-v4"` (our DTS)
- PMIC: AXP313 (`CONFIG_AXP313_POWER=y`) in place of AXP305, with `CONFIG_AXP_DCDC3_VOLT=1500`. DCDC3 feeds the DDR3. U-Boot's AXP313 default of 1.1 V is meant for LPDDR4 boards and would likely stop the DRAM working.
- keep `CONFIG_SUNXI_DRAM_H616_DDR3_1333=y`
- DRAM tuning from Orange Pi Zero2: `DX_ODT=0x08080808`, `DX_DRI=0x0e0e0e0e`, `CA_DRI=0x0e0e`, `TPR6=0x33808080`, `TPR10=0xf83438`

**Risk:** the MCore's DRAM tuning may differ. Signs of it are an SPL hang after "DRAM:" or memory test failures.

**Fallback for bring-up only:** boot with the vendor SPL+U-Boot. It is in `firmware-images/extracted-v3.1.0/bootloader-spl-uboot.bin`, SHA-256-verified from the official release. Meanwhile, recover its DRAM values by disassembling the SPL.

## Kernel config essentials

Start from `arm64 defconfig` and make sure these are enabled:

- **SoC:** `ARCH_SUNXI`, `PINCTRL_SUN50I_H616`, `SUN50I_H616_CCU`, `MFD_AXP20X_I2C` + `REGULATOR_AXP20X`, `I2C_MV64XXX`, `RTC_DRV_PCF8563`, `MMC_SUNXI`, `SUNXI_WATCHDOG`, `THERMAL`/`SUN8I_THERMAL`, `GPIO_CDEV`
- **USB host and capture:** `USB_EHCI_HCD_PLATFORM`, `USB_OHCI_HCD_PLATFORM`, `USB_VIDEO_CLASS`, `SND_USB_AUDIO` (HDMI audio from the MS2131)
- **USB gadget:** `USB_MUSB_HDRC` + `USB_MUSB_SUNXI` (gadget or dual role), `USB_CONFIGFS` with `F_HID`, `F_MASS_STORAGE`, `F_NCM`/`F_ECM`, `F_ACM`
- **Network:** `DWMAC_SUN8I` (EMAC1), the X-Powers AC200/AC300 EPHY driver, `RTW88_8723DS`, `BT_HCIUART_RTL`
- **Front panel and LEDs:** `SPI_SUN6I` + `SPI_SPIDEV`, `LEDS_GPIO` + heartbeat trigger
- **Hardening:** `CONFIG_MODULE_SIG` (our key), `STRICT_DEVMEM`, `SECURITY_LOCKDOWN_LSM` (optional), no debugfs in production

## Build host

Build on the Mac (Apple Silicon is aarch64, so builds are native) inside a Linux VM or container: OrbStack, Docker Desktop or UTM.

Everything is scripted in this repo so a build can be reproduced from a clean checkout.

## Milestones

| # | Milestone | Needs | Done when |
| --- | --- | --- | --- |
| M0 | Device tree + plan | — | **this commit** (DTS compiles against mainline; board-specific values match the vendor DT) |
| M1 | Bench setup | 3.3 V USB-serial adapter, spare microSD, isolated LAN | serial pads found on the board |
| M2 | First boot | U-Boot + v7.4 kernel + minimal rootfs | login on serial console |
| M3 | Peripherals | — | target sees a USB keyboard; `v4l2-ctl` captures from MS2131; Wi-Fi up; Ethernet up (see `ethernet.md`); RTC, LEDs, ATX pins verified |
| M4 | kvmd | Arch Linux ARM + PiKVM packages | browser shows video and controls the target; mass storage boots an ISO; ATX power/reset work |
| M5 | Hardening | — | read-only root, SSH keys only, own TLS cert, kvmd auth + 2FA, firewall (deny egress), scripted reproducible build |
| M6 | Optional | — | front-panel LCD status daemon (ours); Cedar H.264 (decision: closed libs or not) |

## Open questions (answer on hardware)

1. AC200 or AC300 EPHY? Is the chip an H616 or an H618? See `ethernet.md`.
2. Do the Orange Pi Zero2 DDR3 parameters work on the MCore?
3. Are the ATX pins unchanged from 2.x, and is the logic active-high?
4. ~~Where are the UART0 pads on the carrier?~~ Answered: an on-board CH340 exposes UART0 over USB-C.
5. Is there an SPI NOR flash on SPI0 (vendor DT declares one)?
6. Does the MS2131 expose audio as a UAC device?
