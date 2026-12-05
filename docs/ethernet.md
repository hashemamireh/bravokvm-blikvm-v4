# Ethernet on the BliKVM v4

## Hardware

- **MAC:** the RJ45 port is driven by the H616's **EMAC1**, a 10/100 RMII MAC.
- **PHY:** EMAC1 is wired inside the package, over PA0–PA9, to a co-packaged X-Powers EPHY.
- **Which EPHY: AC300, confirmed on hardware.** SID efuse offset `0x2c` reads `06 05`, i.e. 0x0506:
  - bit 8 = 1: AC300
  - calibration code: 6
  - bit 9 = 0: no low-calibration tuning

## Why the first boot had no Ethernet

- **The vendor never initialises the EPHY in Linux.** Their U-Boot (Armbian 2021.10) powers it up and programs the EMAC1 syscon register. Their kernel then treats it as a plain `Generic PHY` at MDIO address 0, and the link comes up at 100 Mbps.
- **Mainline U-Boot does neither.** So on our first boot the PHY was unpowered and reported no link modes, and the boot failed with:

  ```
  validation of rmii with support ...6280 ... failed: -EINVAL
  cannot attach to PHY (error: -EINVAL)
  ```

## Fix: let Linux power the EPHY

Mainline v7.4 has the three pieces:

- `allwinner,sun50i-h616-emac1`
- the AC200/AC300 EPHY driver (`CONFIG_XPOWERS_ACX00_PHY`)
- the `x-powers,ac300-ephy-package` binding

The AC300 package needs a 24/25/27 MHz input clock and the efuse configuration word. The device tree supplies:

- `clocks = <&ac300_pwm_clk>`: a `pwm-clock` at 24 MHz on **PWM5 / PA12**, which is wired to the AC300 inside the package. This follows Jernej Skrabec's H616 AC300 description, carried by LibreELEC.
  - It needs the H616 PWM driver, which is not mainline yet: `patches/linux/0012`–`0015`.
  - It also needs `CONFIG_PWM_SUN20I` and `CONFIG_COMMON_CLK_PWM`.
- `nvmem-cells = <&ephy_configuration>`: a 2-byte SID cell at `0x2c`.
- `vcc-supply = <&reg_dldo1>`: the 3.3 V supply.

**First attempt, a failure.** I first used the CCU's 25 MHz EPHY clock (`CLK_EMAC_25M`), with `patches/linux/0001` fixing its reported rate:

- The AC300 driver bound, and `emac-25m` read 25000000.
- The PHY still returned all-zero registers: supported modes `0x6280` (no speeds), and `cannot attach to PHY (-EINVAL)`.
- So the AC300 runs from the PWM5 clock, not that one.

Patch 0001 stays: it is a correct upstream fix.

## Fallbacks if it still does not link

- **Wi-Fi:** RTL8723DS, `rtw88_8723ds`. Set `WIFI_ESSID=` and `WIFI_PASSWD=` in `/boot/pikvm.txt` before first boot.
- **USB Ethernet:** an adapter on a host port.
- **Diagnostics:**

  ```sh
  dmesg | grep -iE 'ac300|ephy|dwmac|eth0'
  cat /sys/kernel/debug/clk/emac-25m/clk_rate
  cat /sys/bus/mdio_bus/devices/*/phy_id
  ```
