# Kexts, ACPI and drivers

OpenCore: `DBG-109-2026-10-19`

## Kexts

Load order matches `Kernel → Add`.

| Kext | Version | Enabled | Note |
|---|---|---|---|
| Lilu | 1.7.3 | true |  |
| AMFIAnchor | 0.1.2 | true | WhateverXe graphics stack (load before AMFIPass) |
| AMFIAnchorInjector | 1.0.0 | true | WhateverXe graphics stack (MinKernel 20.0.0, MaxKernel 25.99.99) |
| AMFIPass | 1.4.1 | true |  |
| WhateverXe | 0.8.7 | true | 0.8.7 + Blade 18 patch, see [`Extras/whateverxe`](../Extras/whateverxe) |
| IOSkywalkFamily | 1.0 | true | Ventura IOSkywalkFamily (OCLP) for AirportItlwm |
| IO80211FamilyLegacy | 12.0 | true | Ventura IO80211FamilyLegacy (OCLP) for AirportItlwm |
| AirportItlwm | 1.0.0 | true | BE200 Tahoe alpha build |
| BlueToolFixup | 2.7.3 | true |  |
| BrightnessKeys | ? | true |  |
| CpuTopologyRebuild | 2.0.2 | true |  |
| ECEnabler | 1.0.6 | true |  |
| IntelBTPatcher | 2.5.0 | true |  |
| IntelBluetoothFirmware | 2.5.0 | true |  |
| NVMeFix | 1.1.4 | true |  |
| RTL812xLucy | 1.1.1 | true |  |
| RestrictEvents | 1.1.7 | true |  |
| VirtualSMC | 1.3.9 | true |  |
| SMCBatteryManager | 1.3.9 | true |  |
| SMCLightSensor | 1.3.9 | true |  |
| SMCProcessor | 1.3.9 | true |  |
| SMCSuperIO | 1.3.9 | true |  |
| Sinetek-rtsx | 9.0.0 | true |  |
| USBToolBox | ? | true |  |
| VoodooI2C/Contents/PlugIns/VoodooI2CServices | 1.0 | true |  |
| VoodooI2C/Contents/PlugIns/VoodooGPIO | 1.1 | true |  |
| VoodooI2C/Contents/PlugIns/VoodooInput | 1.1.7 | true |  |
| VoodooI2C | 2.9.1 | true |  |
| VoodooI2CHID | 1.0 | true |  |
| WhateverGreen | 1.7.2 | false | disabled |
| XHCI-unsupported | 0.9.2 | true |  |
| AppleALC | 1.9.8 | true |  |
| UTBMap | 1.1 | true | USB map (replaces UTBDefault) |
| SMCNvidiaGPU | 2.1 | true | RTX 4080 sensors (NullMoth) |
| CPUFriend | 1.3.0 | true |  |
| CPUFriendDataProvider | 1.0.1 | true | EPP 0x40 |

## ACPI

| SSDT | Enabled | Note |
|---|---|---|
| SSDT-SBUS.aml | true |  |
| SSDT-Disable_Network_RP08.aml | false |  |
| SSDT-HYBRID-DGPU-OFF.aml | true | Turns the RTX 4080 off in Hybrid mode only. Source: [`Extras/acpi-src`](../Extras/acpi-src) |
| SSDT-EC.aml | true |  |
| SSDT-GPI0.aml | true |  |
| SSDT-MCHC.aml | true |  |
| SSDT-PLUG-ALT.aml | true |  |
| SSDT-RTCAWAC.aml | true |  |
| SSDT-USB-Reset.aml | true |  |
| SSDT-USBX.aml | true |  |
| SSDT-XOSI.aml | true |  |
| SSDT-PNLF.aml | true | Backlight device under `GFX0` (Windows-safe). Source: [`Extras/acpi-src`](../Extras/acpi-src) |

## ACPI patches

| Comment | Enabled |
|---|---|
| GPI0 _STA to XSTA Rename | true |
| _OSI to XOSI rename - requires SSDT-XOSI.aml | true |
| NV backlight BLPG count 0x20 to 7 | true |
| NV backlight MLBL count 0x20 to 7 | true |

## Kernel → Block

| Identifier | Comment |
|---|---|
| `com.apple.iokit.IONDRVSupport` | boot framebuffer IONDRVFramebuffer steals index 0 from NVRMFB |
| `com.apple.iokit.IOSkywalkFamily` | Allow Ventura IOSkywalkFamily for BE200 Wi-Fi |
| `com.apple.driver.AppleEthernetRL` | Tahoe native Realtek driver (needs Tahoe Skywalk); RTL812xLucy is used instead |

## Drivers

- apfs_aligned.efi
- HfsPlus.efi
- OpenRuntime.efi
- ResetNvramEntry.efi
