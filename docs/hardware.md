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
| Debug console UART0 | PH0 TX, PH1 RX | — | 115200 8N1, 3.3 V. Find the pads on the board. |
| microSD (MMC0) | PF0–PF5, CD PF6 (active low) | — | only storage; eMMC (MMC2) unused |
| Wi-Fi RTL8723DS (MMC1 SDIO) | PG0–PG5 | — | mainline `rtw88_8723ds` |
| Bluetooth (UART1) | PG6–PG9; enable PG19, dev-wake PG17, host-wake PG16 | — | `realtek,rtl8723ds-bt` |
| Ethernet EMAC1 (RMII, internal) | PA0–PA9 | — | see `ethernet.md` |
| USB0 OTG (to target) | — | — | peripheral only: HID, mass storage, etc. |
| USB1 VBUS enable | PC8 | 72 | |
| HDMI capture MS2131 | USB1 port 1 | — | `/dev/v4l/by-path/platform-5200000.usb-usb-0:1:1.0-video-index0`, UVC MJPEG/YUYV |
| RTC PCF8563 (I2C1) | PI7, PI8 | — | address 0x51 |
| PMIC AXP313A (R_I2C) | PL0/PL1 | — | address 0x36; DCDC3 = 1.5 V (DDR3) |
| LED heartbeat | PC13 | 77 | active high |
| LED status | PI5 | 261 | active low |
| LCD ST7789 240×240 (SPI1, spidev1.0) | PH6 CLK, PH7 MOSI, PH8 MISO, PH5 CS | — | |
| LCD DC | PI3 | 259 | |
| LCD reset | PI6 | 262 | |
| LCD backlight | PI4 | 260 | |
| Button "page" | PI2 | 258 | measured by BliCube |
| Button "backlight" | PI1 | 257 | measured by BliCube |
| ATX power button (out) | PH4 | 228 | from 2.x, **unverified** |
| ATX reset button (out) | PI16 | 272 | from 2.x, **unverified** |
| ATX power LED (in) | PH10 | 234 | from 2.x, **unverified** |
| ATX HDD LED (in) | PH9 | 233 | from 2.x, **unverified** |

## Vendor firmware v3.1.0 facts

- **Kernel:** Linux 6.6.63 built with Buildroot 2024.02.9; out-of-tree Cedar VE encoder driver.
- **Bootloader:** U-Boot 2021.10-armbian. The SPL sits at 8 KiB and the FIT at 48 KiB on the card.
- **microSD layout:**
  - p1 FAT 16 MiB (U-Boot env / RAUC state)
  - p2/p3 FAT 128 MiB (boot A/B)
  - p5/p6 squashfs 512 MiB (rootfs A/B)
  - p7 ext4 (data)
- **3.1.0 hardware testing:** the release notes say v3.1.0 hardware validation covered Pi 4B and RV1126B only.
