# Kernel patches

Applied in order by `scripts/build-kernel.sh` (`git apply`).

| Patch | Source | Why |
| --- | --- | --- |
| `0001-clk-sunxi-ng-h616-fix-emac-25m-clock` | Armbian / [lore](https://lore.kernel.org/r/20261110-h616-clk-emac-spdif-v1-1-e5e36e8963e4@gmail.com) (acked) | The H616 EPHY 25 MHz clock reports 200 MHz in mainline. Correct upstream fix, but the final Ethernet setup does not use that clock. |
| `0027`–`0030-hilliard-*` | James Hilliard, "h616-pwm" v12 on linux-arm-kernel (Nov 2026), via [USA-RedDragon/blikvm](https://github.com/USA-RedDragon/blikvm) | H616 PWM support in `pwm-sun8i`. It exports each channel's 24 MHz bypass as a clock: `<&pwm 5>` is the AC300 EPHY's input clock. |
| `0031-hilliard-net-phy-xpowers-prevent-TX-trim-wraparound` | James Hilliard, "[PATCH net v2] net: phy: xpowers: prevent TX trim wraparound on AC200 and AC300" (netdev, Dec 2026) | The driver turned the AC300's TX trim from the factory 6 into −7, near the weakest TX level, and the link to some partners kept dropping. Programs the factory value; tested on this board at the author's request (`docs/ethernet.md`). Replaces the old local workaround, patch 0040. |
| `0112`, `0115`–`0125-reddragon-*` | Jacob McSwain, [USA-RedDragon/blikvm](https://github.com/USA-RedDragon/blikvm) `kernel/` 0012, 0015–0025 at `dc4132dc82db` (GPL-2.0-only; the encoder in 0015 comes from woffko/Hardened-BliKVM) | `sun50i-ve`: the H616 video engine decodes JPEG and encodes H.264 through `/dev/sun50i-ve` (`docs/h264.md`). Their 0013 and 0014 (binding, DT node) are already in v7.4 and are not carried. 0116's `drivers/misc/Makefile` hunk was refitted to v7.4's context. |
| `0126-bravokvm-misc-sun50i-ve-refuse-to-probe-without-an-IOMMU` | ours | The driver ran without the IOMMU and only logged "IOMMU off"; the engine could then reach any memory. Now probe fails instead. |
| `0127-bravokvm-misc-sun50i-ve-let-kernel-callers-use-decode-and-enc` | ours | Session open/close and the decode/encode functions usable with kernel buffers, for 0128. The misc device behaves as before. |
| `0128-bravokvm-misc-sun50i-ve-add-a-V4L2-stateful-H.264-encoder` | ours | `/dev/video11`: MJPEG/JPEG in, H.264 out, headers and rate control in the kernel; what ustreamer and Janus use (`docs/h264.md`). |
| `1001`–`1004`, `1101`–`1103`, `1201`, `1202`, `1301`, `1303`, `1304`, `1401` `-pikvm-*` | [pikvm/packages](https://github.com/pikvm/packages/tree/master/packages/linux-rpi-pikvm) `linux-rpi-pikvm` | PiKVM's USB gadget fixes. **1101 is required:** kvmd-otg writes `lun.0/inquiry_string_cdrom`. **1102** presents ISOs too big for CD addressing (over about 2.28 GB, e.g. most Windows and many Linux installers) as a DVD; before it, the kernel cut them off at that size. **1002** lets keyboard input wake a sleeping target (kvmd sets `wakeup_on_write`). **1401** lets kvmd bind remote images over NBD without root. 1001–1003, 1102, 1103 and 1401 were rebased onto v7.4-rc5; each says what changed. |

Not carried from PiKVM's set:

- **1002's `drivers/usb/dwc2` part:** remote wakeup for the Raspberry Pi's USB controller. The BliKVM v4 uses MUSB, which already implements wakeup.
- **1302** (stop UVC video on disconnect): it calls `uvcg_video_disable()` from the USB completion handler, which may sleep in v7.4's version, and v7.4 already cancels the queue on disconnect. Only kvmd's webcam mode (`kvmd-ucamera`, off by default) would use it.
