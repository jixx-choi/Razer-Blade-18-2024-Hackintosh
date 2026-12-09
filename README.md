# Razer Blade 18 (2024) Hackintosh — OpenCore EFI

<p align="left">
  <img src="https://dl.razerzone.com/src2/14072/14072-1-en-v1.png" alt="Razer Blade 18 (2024)" width="200">
</p>

OpenCore EFI for the **Razer Blade 18 (2024, RZ09-0509)** running **macOS Tahoe 26**.

One EFI covers both BIOS GPU modes:

- **Discrete only**: RTX 4080 Laptop accelerated by the [NullMoth](https://github.com/nullmoth/nvidia-macos-driver) NVIDIA driver.
- **Hybrid**: Intel iGPU drives the panel through [WhateverXe](https://github.com/b00t0x/WhateverXe) (patched), and the RTX 4080 is powered off for battery life. See [`docs/igpu-hybrid.md`](docs/igpu-hybrid.md).

> ⚠️ This EFI is tuned for one specific machine. Use it as a reference, generate your **own** SMBIOS serials, and back up your working EFI before trying it.

## Hardware

| Component | Model | Status |
|---|---|---|
| Laptop | Razer Blade 18 (2024), RZ09-0509 |  |
| CPU | Intel Core i9-14900HX (Raptor Lake-HX, 8P + 16E) | ✅ Working |
| dGPU | NVIDIA GeForce RTX 4080 Laptop (10de:27e0) | ✅ Accelerated (NullMoth) |
| iGPU | Intel UHD Graphics (8086:A788) | ✅ Hybrid mode, WhateverXe 0.8.7 + patch ([details](docs/igpu-hybrid.md)) |
| Display | BOE NE180QDM-NM2 (replacement for NM1), 18" 2560×1600 Mini-LED | ✅ Working (see notes) |
| Audio | Realtek HDA codec, AppleALC `alcid=13` | ✅ Speakers working (see notes) |
| Wi-Fi | Intel Wi-Fi 7 BE200 (320MHz, 802.11a/b/g/n/ac/ax/be)<br> (AirportItlwm Tahoe BE200 alpha + OCLP Ventura IOSkywalkFamily / IO80211FamilyLegacy) | ⚠️ Working, slow download speed |
| Bluetooth | Intel BE200 Bluetooth<br> (IntelBluetoothFirmware + IntelBTPatcher + BlueToolFixup) | ✅ Working |
| Ethernet | Realtek RTL8125 2.5GbE (RTL812xLucy) | ✅ Working |
| Memory | DDR5-5600 SO-DIMM 16GB*2<br> Samsung M425R2GA3BB0-CWMOD |  |
| Trackpad | I2C HID<br> (VoodooI2C + VoodooI2CHID, polling mode) | ✅ Working |
| SD Card Reader | Realtek PCIE CardReader<br> (VEN_10EC & DEV_525A, Sinetek-rtsx) | ✅ Working |
| SSD 1	| Samsung PM9A1 1 TB (MZVL21T0HCLR)| ✅ Windows 11 Installed |
| SSD 2 | Samsung PM981 256 GB (MZVLB256HAHQ) | ✅ Mac OS Installed |

## Software

| Item | Version |
|---|---|
| macOS | Tahoe 26.7.1 |
| SMBIOS | MacBookPro16,2 |
| Bootloader | OpenCore — see [`docs/kexts.md`](docs/kexts.md) |
| NVIDIA driver | NullMoth 2.5.x |
| iGPU driver | WhateverXe 0.8.7 + [Blade 18 patch](Extras/whateverxe) |

The full kext list with versions is in [`docs/kexts.md`](docs/kexts.md).

## What works

- [x] RTX 4080 Laptop acceleration (Metal) via NullMoth
- [x] Native 2560×1600 at 60 / 240 / 300 Hz, HiDPI 2048×1280 at 240 Hz (Discrete only mode, `nvfbhidpi=1`)
- [x] **Backlight control** (NBCI `_DSM` with an ACPI patch, see below)
- [x] Built-in speakers (AppleALC layout 13 + speaker amp init script)
- [x] Battery status and charging, including USB-C PD charging
- [x] CPU name in *About This Mac* (RestrictEvents)
- [x] Display name and native color profile (display override)
- [x] **Intel iGPU in Hybrid mode**: internal panel, 2560×1600 / HiDPI 2048×1280 @ 60 Hz (10 bpc) or **120 Hz** (8 bpc), Metal, PWM brightness, H.264 hardware decode
- [x] **HDR10 output to the internal panel in Hybrid mode** (the panel switches to HDR and back to SDR correctly; app-level HDR still missing, see below)
- [x] **RTX 4080 powered off in Hybrid mode** (~15 W saved, ~52 W → ~35 W while playing video)
- [x] Windows boots through OpenCore (no `ACPI_BIOS_ERROR` with the Windows-safe `SSDT-PNLF`)

## What doesn't work / known issues

- [ ] **Hybrid mode GPU hangs**: WhateverXe's render ring occasionally hangs (WindowServer watchdog). Not caused by the display patch. See [`docs/igpu-hybrid.md`](docs/igpu-hybrid.md#known-issues).
- [ ] **Hybrid mode HDR in apps**: macOS reports EDR headroom 1 for the panel, so Lightroom / Chrome / YouTube don't show HDR content brighter than SDR white.
- [ ] Hybrid mode: 240 Hz needs DSC, 90 Hz is not offered by macOS.
- [ ] Ports wired to the RTX 4080 (e.g. HDMI) don't work in Hybrid mode, because the GPU is powered off.
- [ ] **Sleep**: wake reboots the machine, so sleep is disabled (`pmset`).
- [ ] **HDR**: works on Windows. Not available on macOS with NullMoth.
- [ ] Brightness starts at 100% after an NVRAM reset (it is kept across normal reboots)

## Key configuration

<details>
<summary><b>Backlight (ACPI patch)</b></summary>

The NBCI backlight methods return an empty package because of the package count in the OEM SSDT. Patch it under `ACPI → Patch`:

| Comment | Find | Replace | OemTableId | TableSignature | Count |
|---|---|---|---|---|---|
| BLPG package count | `QkxQRxJEBiA=` | `QkxQRxJEBgc=` | `T2VtTnYyVAA=` | `U1NEVA==` | 1 |
| MLBL package count | `TUxCTBJDBiA=` | `TUxCTBJDBgc=` | `T2VtTnYyVAA=` | `U1NEVA==` | 1 |

Then add `nvrmacpibl=1` to boot-args.

</details>

<details>
<summary><b>Boot-args</b></summary>

```
nvrmacpibl=1 debug=0x100 nvfbderived=1 keepsyms=1 ctrsmt=full -ibtcompatbeta
revpatch=sbvmm,cpuname revcpu=1 nvfb=1 nvaccel=1 nvfbheads=4 -nvkmsnosmooth
amfi_get_out_of_my_way=0x1 amfi=0x80 ipc_control_port_options=0 alcid=13 alcverbs=1
-vi2c-force-polling nvfbhidpi=1 -nvrmtgp=1 nvfb10bit=1 nvfbvrr=1 nvfbhdr=1
-amfipassbeta -allow3d -disablegfxfirmware -igfxdvmt -wex-edp-fix-training
```

| Arg | Purpose |
|---|---|
| `nvrmacpibl=1` | Backlight through ACPI NBCI (NullMoth) |
| `alcid=13`, `alcverbs=1` | AppleALC layout for this codec |
| `nvfb=1 nvaccel=1 nvfbheads=4 -nvkmsnosmooth` | NullMoth framebuffer and acceleration |
| `amfi_get_out_of_my_way=0x1 amfi=0x80 ipc_control_port_options=0` | Required by NullMoth |
| `revpatch=sbvmm,cpuname revcpu=1` | RestrictEvents: OTA updates + CPU name |
| `ctrsmt=full` | CpuTopologyRebuild: P-core / E-core topology |
| `-ibtcompatbeta` | IntelBluetoothFirmware on newer macOS |
| `-vi2c-force-polling` | VoodooI2C trackpad in polling mode |
| `debug=0x100 keepsyms=1` | Keep panic logs readable (optional) |
| `nvfbderived=1 nvfbhidpi=1 -nvrmtgp=1 nvfb10bit=1 nvfbvrr=1 nvfbhdr=1` | NullMoth display options (Discrete only mode) |
| `-amfipassbeta -allow3d -disablegfxfirmware -igfxdvmt` | WhateverXe / AMFIPass (Hybrid mode) |
| `-wex-edp-fix-training` | Blade 18 patch: eDP power cycle and power-well repair. **Required** in Hybrid mode, the panel stays black without it |

</details>

<details>
<summary><b>Speakers</b></summary>

Layout 13 enables the codec, but the speaker amplifiers need extra verbs after every boot. [`Extras/speakers`](Extras/speakers) contains a LaunchDaemon that sends them at boot (requires `alc-verb` from AppleALC).

```bash
cd Extras/speakers && sudo bash install.sh
```

</details>

### Sleep

```bash
sudo pmset -a sleep 0 hibernatemode 0 standby 0 autopoweroff 0
```

## Installation

1. Generate your own SMBIOS (**MacBookPro16,2**) with [GenSMBIOS](https://github.com/corpnewt/GenSMBIOS) and fill `PlatformInfo → Generic` (`SystemSerialNumber`, `MLB`, `SystemUUID`, `ROM`). The values in this repo are blank.
2. Copy `EFI` to the EFI partition of your USB drive or SSD.
3. Install NullMoth by following its own instructions.
4. Install the speaker script from `Extras/speakers`.

## BIOS settings

Razer's BIOS exposes very few options. These are the ones that matter:

| Setting | Value |
|---|---|
| BIOS version | 1.04 / EC 1.2 |
| Secure Boot | Disabled |
| Undervolting Protection | Disabled |
| GPU Mode (MUX) | **Discrete only** (RTX 4080, NullMoth) or **NVIDIA / Hybrid** (Intel iGPU, WhateverXe). Both work with the same EFI. |
| CFG Lock | Not exposed in BIOS, handled with `AppleXcpmCfgLock` in config.plist |

## Credits

- [Acidanthera](https://github.com/acidanthera): OpenCore, Lilu, AppleALC, VirtualSMC, RestrictEvents, BrightnessKeys, NVMeFix, BlueToolFixup ([BrcmPatchRAM](https://github.com/acidanthera/BrcmPatchRAM))
- [NullMoth](https://github.com/nullmoth/nvidia-macos-driver): NVIDIA driver for macOS
- [b00t0x/WhateverXe](https://github.com/b00t0x/WhateverXe): Intel Xe / Raptor Lake iGPU support, AMFIAnchor
- Mochen-wu: ASUS G614JVR WhateverXe work (eDP repair approach and original SSDT-PNLF)
- [OpenIntelWireless/itlwm](https://github.com/OpenIntelWireless/itlwm): AirportItlwm
- [acidanthera/CPUFriend](https://github.com/acidanthera/CPUFriend): CPUFriend
- [OpenIntelWireless/IntelBluetoothFirmware](https://github.com/OpenIntelWireless/IntelBluetoothFirmware): IntelBluetoothFirmware, IntelBTPatcher
- [Mieze/RTL812xLucy](https://github.com/Mieze/RTL812xLucy): Realtek RTL8125 Ethernet
- [VoodooI2C](https://github.com/VoodooI2C/VoodooI2C): I2C trackpad
- [b00t0x/CpuTopologyRebuild](https://github.com/b00t0x/CpuTopologyRebuild): hybrid CPU topology
- [1Revenger1/ECEnabler](https://github.com/1Revenger1/ECEnabler): battery EC reads
- [cholonam/Sinetek-rtsx](https://github.com/cholonam/Sinetek-rtsx): Realtek card reader
- [USBToolBox](https://github.com/USBToolBox/kext): USB
- [RehabMan/OS-X-USB-Inject-All](https://github.com/RehabMan/OS-X-USB-Inject-All): XHCI-unsupported
- [Dortania](https://github.com/dortania): OpenCore Install Guide, AMFIPass (from OpenCore Legacy Patcher)
- Speaker verb sequence adapted from [yadu-tv/rb14-2023-audio-fix](https://github.com/yadu-tv/rb14-2023-audio-fix)

