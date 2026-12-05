# Ethernet on the BliKVM v4

## What we know

- **The MAC:** the RJ45 port is driven by the H616's **EMAC1**. EMAC1 is a 10/100 RMII MAC wired *inside the package*, over PA0–PA9, to a co-packaged X-Powers EPHY. That EPHY is an AC200 on H616 or an AC300 on H618.
- **The vendor kernel (6.6.63) has no AC200/AC300 driver.** It describes a generic clause-22 PHY at MDIO address **0** and uses the delay properties `rx-delay-ps = 3100` and `tx-delay-ps = 700`.
- **The vendor U-Boot DT (Armbian 2021.10) describes the PHY at MDIO address 16 (0x10).** The mainline binding says that AC300 package-control registers sit at "16 plus the link PHY address". So U-Boot most likely powers up an **AC300** through MDIO address 16, and Linux then finds the link PHY at 0.
- **Mainline Linux v7.4** gains all three pieces it needs:
  - `allwinner,sun50i-h616-emac1` (stmmac sun8i variant; RMII only, no delay properties)
  - the AC200/AC300 EPHY driver and the `x-powers,{ac200,ac300,acx00}-ephy-package` binding
  - the AC200 MFD (I2C) driver

  The H616 PWM driver (needed as AC200's 24 MHz clock) and the SoC dtsi node for EMAC1 are not upstream yet. Our board DTS adds the EMAC1 node itself.

## Phase 1 (current DTS)

Same approach as the vendor: a generic C22 PHY at address 0, relying on the bootloader to power the EPHY. This works only if our U-Boot does the same AC300 power-up as the vendor's. Mainline U-Boot probably does not, so phase 1 may only work with the vendor bootloader.

Fallbacks for network access during bring-up:

- **Wi-Fi:** RTL8723DS through mainline `rtw88_8723ds`.
- **USB Ethernet:** an adapter on the USB host port.
- **USB gadget network:** the USB-C port to the Mac, as gadget `ncm`/`ecm`.

## Phase 2 (once phase 1 has told us AC200 or AC300)

If it is an AC300, which is likely, replace the MDIO child in the DTS with:

```dts
mdio1: mdio {
	compatible = "snps,dwmac-mdio";
	#address-cells = <1>;
	#size-cells = <0>;

	ephy_package: ethernet-phy-package@0 {
		compatible = "x-powers,ac300-ephy-package";
		reg = <0>;
		#address-cells = <1>;
		#size-cells = <0>;
		vcc-supply = <&reg_dldo1>;
		/* TODO: input clock (24/25/27 MHz) and SID calibration nvmem cell. */

		int_ephy: ethernet-phy@0 {
			compatible = "ethernet-phy-id0044.1400";
			reg = <0>;
		};
	};
};
```

To settle the question on the hardware:

- **Serial console:** in U-Boot, `mdio list` and `mdio read 0x10 0` show whether address 16 answers.
- **Linux:** `cat /sys/bus/mdio_bus/devices/*/phy_id` shows the link PHY's ID, which should be `0x00441400`.
- **SoC variant:** the SID read by U-Boot (`H616` vs `H618` in the boot banner).
