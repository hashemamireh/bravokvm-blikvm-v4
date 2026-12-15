# BliKVM v4 hardware reference

**Board:** MangoPi MCore (Allwinner H616, quad Cortex-A53) on the BliKVM v4 carrier.

**Sources:**

- the device trees in BliCube's v3.1.0 image (`reference/vendor-v3.1.0/`)
- its root filesystem
- BliKVM 2.x open-source code (`package/kvmd-atx/atx.c`, pre-`124c5fd5`)

**Linux GPIO numbers:** sunxi numbering is `bank × 32 + pin`, with A=0, C=2, F=5, G=6, H=7 and I=8. On mainline, use `gpiochip0` line offsets with the same numbers.

## Pins

| Function | Pin(s) | Linux GPIO | Notes |
| --- | --- | --- | --- |
| Debug console UART0 | PH0 TX, PH1 RX | — | 115200 8N1. Exposed through an on-board CH340 USB-serial on a USB-C port (`/dev/cu.usbserial-*` on macOS), which also powers the board. |
| microSD (MMC0) | PF0–PF5, CD PF6 (active low) | — | only storage; eMMC (MMC2) unused |
| Wi-Fi RTL8723DS (MMC1 SDIO) | PG0–PG5 | — | mainline `rtw88_8723ds`; works |
| Bluetooth (UART1) | PG6–PG9; enable PG19, dev-wake PG17, host-wake PG16 | — | `realtek,rtl8723ds-bt`; disabled in our DTS (not needed for a KVM) |
| Ethernet EMAC1 (RMII, internal) | PA0–PA9 | — | works at 100 Mbps; see `ethernet.md` |
| USB0 OTG (to target) | — | — | peripheral only; HID and mass storage (CD/DVD) work |
| USB1 VBUS enable | PC8 | 72 | |
| HDMI capture MS2131 | USB1 port 1 | — | `/dev/v4l/by-path/platform-5200000.usb-usb-0:1:1.0-video-index0`, UVC MJPEG/YUYV; also a USB audio interface (ALSA card "USB2 Video") |
| RTC PCF8563 (I2C1) | PI7, PI8 | — | address 0x51; battery-backed (CR coin cell), so `rtc0` via a DT alias. Kept time to within 1 s across several minutes without power (2026-12-15). The SoC's own RTC (`rtc1`) loses time without power |
| PMIC AXP313A (R_I2C) | PL0/PL1 | — | address 0x36; DCDC2 = CPU (0.9–1.1 V with DVFS, 480–1320 MHz), DCDC3 = 1.5 V (DDR3) |
| LED heartbeat (blue, inside) | PC13 | 77 | active high |
| LED status (green, front) | PI5 | 261 | active low; lit while kvmd runs. The other LEDs (green and red inside, red on the front) are power indicators, not on a GPIO |
| LCD ST7789 240×240 (SPI1, `/dev/spidev0.0`) | PH6 CLK, PH7 MOSI, PH8 MISO, PH5 CS | — | SPI mode 0, 16 MHz; needs inversion (INVON); mounted turned 90°, so `/usr/lib/blikvm/lcd` counter-rotates the image |
| LCD DC | PI3 | 259 | |
| LCD reset | PI6 | 262 | |
| LCD backlight | PI4 | 260 | |
| Button SW2 ("page") | PI2 | 258 | pulled down on the board; high while pressed; no bounce seen (2026-12-15) |
| Button SW1 ("backlight") | PI1 | 257 | pulled down on the board; high while pressed; no bounce seen (2026-12-15) |
| ATX power button (out) | PH4 | 228 | from 2.x, **unverified** (no ATX PC to test with) |
| ATX reset button (out) | PI16 | 272 | from 2.x, **unverified** (no ATX PC to test with) |
| ATX power LED (in) | PH10 | 234 | from 2.x, **unverified** (no ATX PC to test with) |
| ATX HDD LED (in) | PH9 | 233 | from 2.x, **unverified** (no ATX PC to test with) |

## Confirmed on hardware (vendor 3.1.0, warm reboot, 2026-12-05)

From the UART log (`firmware-images/uart-logs/vendor-3.1.0-reboot.log` in the parent project):

- **SoC:** SoC ID 0x1823, reported by TF-A and U-Boot as "Allwinner H616". H616, H618 and H313 share that ID, so this does not settle AC200 vs AC300.
- **PMIC:** AXP313A. The SPL reports `pmic id is 0x4b`, and Linux reports `AXP20x variant AXP313a found`.
- **DRAM:** 1 GiB, initialised by U-Boot SPL 2021.10-armbian; boot device MMC1 is the microSD.
- **Ethernet works on the vendor stack** in this configuration:
  - U-Boot (`Net: phy interface6`, `eth0: ethernet@5030000`) leaves the EPHY powered.
  - Linux then binds `Generic PHY` at `stmmac-0:00`: `phy/rmii`, link up 100 Mbps full duplex.
  - Linux also warns `Current syscon value is not the default 53fe1 (expect 50000)`, so U-Boot also programs the EMAC1 syscon register.
- **HDMI capture:** `USB2 Video (345f:2131)`, UVC 1.00, enumerated as `usb 3-1` on the EHCI at 0x5200000.
- **Wi-Fi:** `rtw_8723ds` (mainline rtw88), firmware 48.0.0.
- **RTC:** PCF8563 registers as `rtc1`; the SoC's internal RTC is `rtc0`.

## Vendor firmware v3.1.0 facts

- **Kernel:** Linux 6.6.63 built with Buildroot 2024.02.9; out-of-tree Cedar VE encoder driver.
- **Bootloader:** U-Boot 2021.10-armbian. The SPL sits at 8 KiB and the FIT at 48 KiB on the card.
- **microSD layout:**
  - p1 FAT 16 MiB (U-Boot env / RAUC state)
  - p2/p3 FAT 128 MiB (boot A/B)
  - p5/p6 squashfs 512 MiB (rootfs A/B)
  - p7 ext4 (data)
- **3.1.0 hardware testing:** the release notes say v3.1.0 hardware validation covered Pi 4B and RV1126B only.
