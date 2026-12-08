# Intel iGPU (UHD, 8086:A788) in Hybrid mode

Since December 2026 this EFI also boots in the BIOS **Hybrid** GPU mode ("NVIDIA" / Optimus), with the internal panel driven by the Intel iGPU through [WhateverXe](https://github.com/b00t0x/WhateverXe). The same EFI still works in **Discrete only** mode with the RTX 4080 (NullMoth).

| | Discrete only | Hybrid |
|---|---|---|
| Internal panel driven by | RTX 4080 (NullMoth) | Intel UHD (WhateverXe) |
| Resolution | 2560×1600, HiDPI 2048×1280 @ 240 Hz | 2560×1600, HiDPI 2048×1280 @ 60 Hz |
| Refresh rate | 60 / 240 / 300 Hz | **60 Hz only** (120 Hz freezes the display) |
| Brightness | NBCI `_DSM` (`nvrmacpibl=1`) | PWM through `SSDT-PNLF` |
| RTX 4080 | in use | **powered off** by `SSDT-HYBRID-DGPU-OFF` |
| Video decode | NVIDIA | Intel VideoToolbox (H.264 confirmed) |

## Required pieces

### Kexts (order matters)

```
Lilu → AMFIAnchor → AMFIAnchorInjector → AMFIPass → WhateverXe
```

`AMFIAnchor` / `AMFIAnchorInjector`: `MinKernel 20.0.0`, `MaxKernel 25.99.99`.

### WhateverXe 0.8.6 + Blade 18 patch

Stock 0.8.6 leaves the panel black on this machine. The VBT uses panel type `0xFF` and the panel was replaced (NM1 → NM2), so the PnP table entry doesn't match and 0.8.6 drops the panel record. The patch in [`Extras/whateverxe`](../Extras/whateverxe):

1. **Panel profile fallback**: if the VBT asks for `0xFF` and nothing matches, use profile 0.
2. **eDP power cycle and power-well repair** before link training (ported from the ASUS G614JVR work by Mochen-wu). Enabled by the boot-arg `-wex-edp-fix-training`. **Without this boot-arg the panel stays black.**
3. **Backlight**: if the duty is 0 after light-up, set it to 75%. PWM writes are no longer gated on `FUSE_STATUS` bit 24 (on this CPU that bit is clear even though PG1 is up), so brightness changes actually reach the panel.

Build on macOS:

```bash
bash Extras/whateverxe/build-wex-blade18.sh
```

### boot-args (added for WhateverXe)

```
-amfipassbeta -allow3d -disablegfxfirmware -igfxdvmt -wex-edp-fix-training
```

### DeviceProperties

`PciRoot(0x0)/Pci(0x2,0x0)`

| Key | Type | Value |
|---|---|---|
| framebuffer-patch-enable | Data | `01000000` |
| framebuffer-stolenmem | Data | `0000C003` |

## SSDT-PNLF and the Windows 0xA5 crash

The usual `\_SB.PNLF` device breaks **Windows booted through OpenCore** with `ACPI_BIOS_ERROR (0xA5)` on this laptop.

The DSDT has an NVS field called `\PNLF`, and `\_SB.PC00.RP15._INI` reads it without a path (`LNSL = PNLF`). ACPI resolves a bare name by walking up the scopes (`RP15 → PC00 → \_SB → \`), so it finds the `\_SB.PNLF` device before the root field. Windows treats storing a device object into an integer as fatal. macOS ignores the error. Hiding the device with `_STA` doesn't help, because the name still exists.

The SSDT in this repo puts the device at `\_SB.PC00.GFX0.PNLF` instead, which is not on that lookup path. It also returns `_STA = 0` outside macOS and drops `_ADR`. Brightness works the same on macOS.

## SSDT-HYBRID-DGPU-OFF

On macOS the RTX 4080 stayed powered in Hybrid mode and drew about 15 W. The firmware's own power-off path (`\_SB.PC00.PEG1.PXP._OFF`) lives in the OEM table `RplSBUp0`, which **fails to load on macOS** (`AE_NOT_FOUND \_SB.PC00.RP25`, the table opens a scope on a root port that doesn't exist).

`SSDT-HYBRID-DGPU-OFF` repeats what `PXP._OFF` does using objects that do load:

1. `\_SB.PC00.PEG1.DL23`: put the PCIe link into L2/L3
2. `\PIN.ON({P1RE, P1RP})`: assert PERST#
3. `\PIN.OFF({P1PE, P1PP})`: cut the GPU power GPIO

It only runs on macOS (`_OSI("Darwin")`) and only when the iGPU is enabled (`\IGDS != 0`), so it does nothing in Discrete only mode or on Windows. When it has run, `\_SB.PC00.XHGS` appears:

```bash
ioreg -p IOACPIPlane -w0 | grep -iE "XHG"
system_profiler SPDisplaysDataType | grep Chipset   # Intel UHD only
```

Side effect: ports wired to the RTX 4080 (HDMI etc.) don't work in Hybrid mode.

## Battery (Hybrid, YouTube in Arc, measured with [`Extras/battlog.py`](../Extras/battlog.py))

| Setup | Average draw |
|---|---|
| Hybrid, RTX 4080 on, AV1 (software decode) | ~52.5 W |
| Hybrid, RTX 4080 off, AV1 (software decode) | ~37.3 W |
| Hybrid, RTX 4080 off, H.264 (VideoToolbox, `enhanced-h264ify`) | ~35.2 W |
| same, brightness ~30% instead of ~60% | ~32.2 W |

Battery full charge capacity is about 81.5 Wh, so roughly 2 h 20 min of video.

The CPU package never goes below **Package C2** on macOS. Windows on the same machine doesn't expose Package C6/C8/C10 either (HWiNFO lists only PC2/PC3), so this looks like a platform limit rather than a macOS issue.

## Known issues

- **120 Hz** in Hybrid mode freezes the display. Needs link-rate work in WhateverXe.
- Brightness curve is linear (the NVIDIA path uses Razer's curve).
- HDR untested in Hybrid mode.
- Sleep is still disabled.
