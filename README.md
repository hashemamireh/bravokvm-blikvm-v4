# blikvm-v4-open

Open-source firmware for the **BliKVM v4** (MangoPi MCore, Allwinner H616).

BliCube stopped publishing source for BliKVM 3.x in October 2026. This project replaces the vendor firmware with one built entirely from public source:

- mainline U-Boot
- mainline Linux
- PiKVM's kvmd

**Status:** M0. The device tree is written and compiles against mainline. Nothing has been tested on hardware yet.

## Layout

| Path | What |
| --- | --- |
| `dts/sun50i-h616-blikvm-v4.dts` | Board device tree for mainline Linux v7.4+ |
| `scripts/check-dts.sh` | Compile the DTS against a Linux source tree |
| `docs/PLAN.md` | Architecture, milestones, open questions |
| `docs/hardware.md` | Pin map and vendor firmware facts |
| `docs/ethernet.md` | EMAC1 + AC200/AC300 EPHY notes |
| `reference/vendor-v3.1.0/` | Device trees decompiled from BliCube's v3.1.0 image, for comparison |

## Checking the device tree

Needs `dtc` and a C preprocessor:

```sh
scripts/check-dts.sh /path/to/linux
```

The one expected warning, `/soc: node has a reg or ranges property, but no unit name`, comes from the upstream `sun50i-h616.dtsi`.
