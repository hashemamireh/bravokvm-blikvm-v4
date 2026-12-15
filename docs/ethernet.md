# Ethernet on the BliKVM v4

## Resolution (2026-12-07): working, 100 Mbps/Full, stable with every link partner tried

Two things are needed:

1. **AC300 input clock:** the 24 MHz oscillator through PWM5's bypass, `clocks = <&pwm 5>`, from James Hilliard's H616 PWM v12 series (`patches/linux/0027`–`0030`). Without an input clock the AC300 does not answer on MDIO at all.
2. **The factory TX trim** (`patches/linux/0031`, James Hilliard's "net: phy: xpowers: prevent TX trim wraparound on AC200 and AC300", v2 on netdev). The SID's EPHY calibration code (6 on this board) is a four-bit two's complement TX amplitude trim, which the driver writes to AC300 package control reg `0x06` bits 15:12. Mainline copied the vendor driver's "+3" and wrapped it: 6 + 3 = `0x9`, which is −7, close to the weakest TX level (about 40% less swing). The patch programs the factory 6.

Nothing else: auto MDI/MDI-X and the driver's own tuning values, no local driver properties.

**What the weak TX level did.** The link to most partners was fine (a TP-Link TL-SG105 switch, an Intel I219-V), but a T-Mobile TMO-G4AR gateway dropped it 0.6–0.9 s after most link-ups. How badly depended on the cable: on a long Cat5e cable a workaround (forced MDI and some tuning registers at reset values, the old patch 0040) made it hold; on a short, thin cable nothing did, and only 3–5% of link-ups held.

**With the factory trim** (2026-12-07, straight into the gateway, driver defaults, `upstream/ac300/test-logs/27-v2-long-cable.log` and `28-v2-short-cable.log`):

| | Long cable | Short, thin cable |
| --- | --- | --- |
| Restarts where the first link-up held 10 s and pinged | 10/10 | 10/10 |
| Link drops in the first 75 s after boot (3 boots) | 0, 0, 1 | 0, 0, 0 |
| Trim with the old driver / with 0031 | `0x9` / `0x6` | `0x9` / `0x6` |

The one drop on the long cable came 7.2 s after link-up and recovered in a second: not the 0.6–0.9 s signature.

**Not needed:** the CCU 25 MHz EPHY clock (`CLK_EMAC_25M`). It is off in the final setup and the link is stable. Patch 0001, which fixes that clock's reported rate, is a correct upstream fix but no longer used here.

### If the Ethernet link keeps dropping

- Check with `cat /sys/class/net/eth0/carrier_changes`: it should be 1 or 2 after boot and stay there.
- Try another cable, or put a switch between the BliKVM and the router, and please report it as a GitHub issue with the router model.

### Still open

- **0031 upstream.** Drop it once it is in a kernel release we use.

## History: the MDI and tuning workaround (2026-12-05 to 12-07, superseded)

Everything in this section was measured with the TX trim at −7, so the register effects below were real but secondary: they moved a marginal link over or under the line. Kept for the record.

The final setup has three parts, all needed:

1. **AC300 input clock:** the 24 MHz oscillator through PWM5's bypass, `clocks = <&pwm 5>`, from James Hilliard's H616 PWM v12 series (`patches/linux/0027`–`0030`). Without an input clock the AC300 does not answer on MDIO at all.
2. **Force MDI** (`x-powers,force-mdi`). In MDI-X, which auto mode picks about half the time, autonegotiation completes but the 100 Mbps link drops ~0.7 s later, forever, even with every tuning register at its reset default.
3. **Leave the analog registers at their reset values** (`x-powers,no-analog-tuning`). The mainline driver writes Allwinner's BSP tuning values (also used by Armbian) to pages 6 and 8. Two of them make the link drop the same way: page 8 reg `0x18` = `0x00bc` (reset `0x0007`) even in MDI, and page 6 reg `0x14` = `0x708b` (reset `0x7088`), which caused the 0–11 bounces in the first ~30 s after boot (`upstream/ac300/test-logs/boot-bounces.md`). Leaving all page 6 and page 8 writes out measured the same as leaving out only those two. The page 0–2 setup (xMII clock, power saving off, 10BASE-T filter) is still written.

Items 2 and 3 are local driver properties added by `patches/linux/0040-local-net-phy-acx00-force-mdi-no-analog-tuning.patch`. They are not in the upstream binding, so `dtbs_check` reports them as unexpected.

**Only with one link partner (2026-12-06).** All of this was measured with the board plugged directly into a T-Mobile TMO-G4AR gateway. With a TP-Link TL-SG105 switch, every setting links 10/10, including MDI-X and the upstream driver's values (`upstream/ac300/test-logs/switch-test.md`). Items 2 and 3 cost nothing on the switch. An Intel I219-V (Lenovo M720q) on the gateway, on the short cable where the AC300 almost never holds, links 10/10 at 100 Mbps in auto, forced MDI and forced MDI-X, so the AC300 is the marginal end (`upstream/ac300/test-logs/26-m720q-intel-i219-partner-trials.log`).

Share of link-ups that held with the gateway (`upstream/ac300/test-logs/`):

| Setting | Long cable | Short, thin cable | Switch |
| --- | --- | --- | --- |
| Upstream driver values (auto MDI/MDI-X) | kept dropping | 0.00 | 1.00 |
| Reset values, MDI-X | never held | 0.00 | 1.00 |
| Previous build (MDI, only `0x18` at reset) | 0.25, 0.57 | 0.03 | 1.00 |
| Reset values, MDI | 0.91, 1.00 | 0.03 | 1.00 |
| MDI, `0x18` and `0x14` at reset | 0.92, 1.00 | 0.05 | 1.00 |

**The cable matters with that gateway.** On a short, thin (probably 28 AWG) patch cable, no setting makes link-up reliable, while the same cable works first time through the switch. Most link-ups drop after ~0.7 s and the board keeps retrying, so the link takes from a few seconds to a minute or more to settle (only 3–5% of link-ups hold). Once it holds, it stays up. With the current build (2026-12-07): 6–18 link drops in the first ~40 s of each of 3 boots, then no drops for 25 minutes, including a 5-minute smoke-test watch. So on that cable the link is slow and noisy to come up after each boot, replug or gateway restart, but stable once up.

**Not needed:** the CCU 25 MHz EPHY clock (`CLK_EMAC_25M`). It is off in the final setup and the link is stable. Patch 0001, which fixes that clock's reported rate, is a correct upstream fix but no longer used here.

#### How it was found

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
