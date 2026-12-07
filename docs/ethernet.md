# Ethernet on the BliKVM v4

## Resolution (2026-12-05): working, 100 Mbps/Full, stable

Verified on hardware: no flaps over minutes once the link is up, 0 RX/TX errors, 0% loss pinging the gateway over `eth0`, and DHCP gives an IPv4 address.

The final setup has three parts, all needed:

1. **AC300 input clock:** the 24 MHz oscillator through PWM5's bypass, `clocks = <&pwm 5>`, from James Hilliard's H616 PWM v12 series (`patches/linux/0027`–`0030`). Without an input clock the AC300 does not answer on MDIO at all.
2. **Force MDI** (`x-powers,force-mdi`). In MDI-X, which auto mode picks about half the time, autonegotiation completes but the 100 Mbps link drops ~0.7 s later, forever, even with every tuning register at its reset default.
3. **Keep page 8 reg 0x18 (AFE control) at its reset value `0x0007`** (`x-powers,keep-afe-control`). The `0x00bc` the mainline driver writes (Allwinner's BSP value, also used by Armbian) makes the link flap the same way, even in MDI.

Items 2 and 3 are local driver properties added by `patches/linux/0040-local-net-phy-acx00-force-mdi-keep-afe-control.patch`. They are not in the upstream binding, so `dtbs_check` reports them as unexpected.

**Only with one link partner (2026-12-06).** All of this was measured with the board plugged directly into a T-Mobile TMO-G4AR gateway. With a TP-Link TL-SG105 switch, every setting links 10/10, including MDI-X and the upstream driver's values (`upstream/ac300/test-logs/switch-test.md`). Items 2 and 3 cost nothing on the switch. An Intel I219-V (Lenovo M720q) on the gateway, on the short cable where the AC300 almost never holds, links 10/10 at 100 Mbps in auto, forced MDI and forced MDI-X, so the AC300 is the marginal end (`upstream/ac300/test-logs/26-m720q-intel-i219-partner-trials.log`).

**Remaining boot-time bounces.** With items 2 and 3, the link still bounces 0–11 times in the first ~30 s after boot on the gateway. The cause is a third driver value, page 6 reg `0x14` = `0x708b` (bit 1); its reset value `0x7088` gave no bounces on 7 of 8 boots (`upstream/ac300/test-logs/boot-bounces.md`). Not applied locally yet.

**Not needed:** the CCU 25 MHz EPHY clock (`CLK_EMAC_25M`). It is off in the final setup and the link is stable. Patch 0001, which fixes that clock's reported rate, is a correct upstream fix but no longer used here.

### How it was found

The earlier attempts below were confounded: the auto MDI/MDI-X choice randomised every result. The work was done live over SSH (docs/dev-loop.md):

- A Python SIOCGMIIREG/SIOCSMIIREG tool read and wrote the PHY registers.
- Pulsing the EPHY reset (MDIO 16 reg 0 bit 1) restored the tuning defaults between trials.

The results:

| Condition | Result |
| --- | --- |
| defaults, MDI | stable (3/3) |
| defaults, MDI-X | flapping (3/3); page 0 reg `0x19` read `0880` (`103b` in MDI with link up)[^reg19] |
| MDI + each driver tuning value alone | stable, except page 8 `0x18` = `0x00bc`: flapping. (Missed page 6 `0x14` = `0x708b`, which only holds about 1 link-up in 4; see above.) |
| MDI + all driver values except page 8 `0x18` | stable |
| MDI + all driver values | flapping |
| 10 Mbit only | stable even before any fix |
| forced 100FD, no autonegotiation | flapped like autonegotiation |

[^reg19]: Page 0 reg `0x19` is not a reliable MDI/MDI-X indicator. It also changes with link and autonegotiation state: it read `0800` with the link down and `000b` with autonegotiation off (upstream/ac300/test-logs/, 2026-12-06). Use the MDI mode field of page 0 reg `0x13` for the configured mode.

### Still open

- **Report upstream.** An interoperability report to the AC300 driver author is drafted in `upstream/ac300/` (not sent). A fix-style net patch was dropped once the switch test showed the failures are specific to the gateway.
- **Check the vendor's values.** The vendor firmware (Armbian U-Boot 2021.10 init + Generic PHY) presumably leaves both at values that work; reading its page 0 `0x13` and page 8 `0x18` would confirm.

- **The hardware facts and the debugging history** are in the appendix below.

---

## Appendix: how it was debugged

Kept for reference; the resolution above is what matters. Some earlier conclusions here were later overturned by the MDI/MDI-X finding.

### Hardware

- **MAC:** the RJ45 port is driven by the H616's **EMAC1**, a 10/100 RMII MAC.
- **PHY:** EMAC1 is wired inside the package, over PA0–PA9, to a co-packaged X-Powers EPHY.
- **Which EPHY: AC300, confirmed on hardware.** SID efuse offset `0x2c` reads `06 05`, i.e. 0x0506:
  - bit 8 = 1: AC300
  - calibration code: 6
  - bit 9 = 0: no low-calibration tuning

### Why the first boot had no Ethernet

- **The vendor never initialises the EPHY in Linux.** Their U-Boot (Armbian 2021.10) powers it up and programs the EMAC1 syscon register. Their kernel then treats it as a plain `Generic PHY` at MDIO address 0, and the link comes up at 100 Mbps.
- **Mainline U-Boot does neither.** So on our first boot the PHY was unpowered and reported no link modes, and the boot failed with:

  ```
  validation of rmii with support ...6280 ... failed: -EINVAL
  cannot attach to PHY (error: -EINVAL)
  ```

### Fix: let Linux power the EPHY

Mainline v7.4 has the three pieces:

- `allwinner,sun50i-h616-emac1`
- the AC200/AC300 EPHY driver (`CONFIG_XPOWERS_ACX00_PHY`)
- the `x-powers,ac300-ephy-package` binding

The AC300 package needs a 24/25/27 MHz input clock and the efuse configuration word. The device tree supplies:

- `clocks = <&pwm 5>`: the 24 MHz oscillator routed through **PWM5's hardware bypass** onto PA12, which is wired to the AC300 inside the package.
  - The H616 PWM driver exports that bypass as a clock. The driver is not mainline yet: James Hilliard's v12 series, in `patches/linux/0027`–`0030`, with `CONFIG_PWM_SUN8I`.
  - USA-RedDragon/blikvm uses the same wiring on this module.
- `nvmem-cells = <&ephy_configuration>`: a 2-byte SID cell at `0x2c`.
- `vcc-supply = <&reg_dldo1>`: the 3.3 V supply.

**First attempt, a failure.** I first used the CCU's 25 MHz EPHY clock (`CLK_EMAC_25M`), with `patches/linux/0001` fixing its reported rate:

- The AC300 driver bound, and `emac-25m` read 25000000.
- The PHY still returned all-zero registers: supported modes `0x6280` (no speeds), and `cannot attach to PHY (-EINVAL)`.
- So the AC300 runs from the PWM5 clock, not that one.

Patch 0001 stays: it is a correct upstream fix.

**Second attempt, a failure.** Next came a `pwm-clock` at 24 MHz (`pwms = <&pwm 5 42 0>`) on LibreELEC's H616 PWM driver:

- The PHY attached and autonegotiated 100 Mbps/Full.
- The link then dropped about 1 s later, every time (`Link is Up` / `Link is Down` loops), so DHCP never completed.
- Hilliard's series describes the cause: a `pwm-clock` keeps reporting its configured 24 MHz even when the PWM rounding actually produces 25 MHz. The AC300 is then programmed for the wrong input clock.

The direct bypass-clock provider reports the real rate.

**Third attempt, a failure.** Next came PWM5 bypass as `<&pwm 5>` with Hilliard's driver:

- `clk_summary` shows `pwm-bypass5` at 24000000, consumed by `ethernet-phy-package@0`.
- The link **still** flapped.
- Register sampling with `mii-dump` and inline SIOCGMIIREG:
  - PHY ID `0044:1400` answers at address 0.
  - The control block answers at address 16 (`reg0 = 0x1fb7`: resets deasserted, clocks gated on, 24 MHz selected).
  - Every cycle, autonegotiation completes (`BMSR 0x79ed`, partner `LPA 0xcde1` = 100FD) and the link is up for about 0.7 s.
  - Then the link drops, `LPA` clears and autonegotiation restarts.
- **EEE ruled out:** the EEE advertisement (MMD7 `0x3c`) already reads `0x0`.
- So autonegotiation, which runs at low frequency, works, but the 100BASE-TX signal does not hold.

**Current experiment:** also enable the CCU's 25 MHz EPHY clock (`CLK_EMAC_25M`, 0x970).

- Armbian's CB1 AC300 node feeds both `CLK_EMAC_25M` ("ephy") and a PWM clock.
- The vendor U-Boot enables an "EPHY TX clock".
- For the test it is passed to stmmac as the optional `pclk`, which stmmac enables for the MAC's lifetime.
- If it works, the proper fix is an optional second clock in the AC300 driver.

### Fallbacks if it still does not link

- **Wi-Fi:** RTL8723DS, `rtw88_8723ds`. Set `WIFI_ESSID=` and `WIFI_PASSWD=` in `/boot/pikvm.txt` before first boot.
- **USB Ethernet:** an adapter on a host port.
- **Diagnostics:**

  ```sh
  dmesg | grep -iE 'ac300|ephy|dwmac|eth0'
  cat /sys/kernel/debug/clk/emac-25m/clk_rate
  cat /sys/bus/mdio_bus/devices/*/phy_id
  ```
