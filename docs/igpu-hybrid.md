# Intel iGPU (UHD, 8086:A788) in Hybrid mode

Since December 2026 this EFI also boots in the BIOS **Hybrid** GPU mode ("NVIDIA" / Optimus), with the internal panel driven by the Intel iGPU through [WhateverXe](https://github.com/b00t0x/WhateverXe). The same EFI still works in **Discrete only** mode with the RTX 4080 (NullMoth).

| | Discrete only | Hybrid |
|---|---|---|
| Internal panel driven by | RTX 4080 (NullMoth) | Intel UHD (WhateverXe) |
| Resolution | 2560×1600, HiDPI 2048×1280 @ 240 Hz | 2560×1600, HiDPI 2048×1280 @ 60 / 120 Hz |
| Refresh rate | 60 / 240 / 300 Hz | **60 Hz (10 bpc) / 120 Hz (8 bpc)** |
| Brightness | NBCI `_DSM` (`nvrmacpibl=1`) | PWM through `SSDT-PNLF`, with a minimum duty for the mini-LED backlight |
| HDR toggle | not available | panel switches to HDR10 correctly, but apps don't get EDR headroom yet (see below) |
| RTX 4080 | in use | **powered off** by `SSDT-HYBRID-DGPU-OFF` |
| Video decode | NVIDIA | Intel VideoToolbox (H.264 confirmed) |

## Required pieces

### Kexts (order matters)

```
Lilu → AMFIAnchor → AMFIAnchorInjector → AMFIPass → WhateverXe
```

`AMFIAnchor` / `AMFIAnchorInjector`: `MinKernel 20.0.0`, `MaxKernel 25.99.99`.

### WhateverXe 0.8.7 + Blade 18 patch

Stock WhateverXe leaves the panel black on this machine. The VBT uses panel type `0xFF` and the panel was replaced (NM1 → NM2), so the PnP table entry doesn't match and the panel record is dropped. The patch in [`Extras/whateverxe`](../Extras/whateverxe):

1. **Panel profile fallback**: if the VBT asks for `0xFF` and nothing matches, use profile 0.
2. **eDP power cycle and power-well repair** before link training (ported from the ASUS G614JVR work by Mochen-wu). Enabled by the boot-arg `-wex-edp-fix-training`. **Without this boot-arg the panel stays black.**
3. **Backlight**: if the duty is 0 after light-up, set it to 75%. PWM writes are no longer gated on `FUSE_STATUS` bit 24 (on this CPU that bit is clear even though PG1 is up), so brightness changes actually reach the panel.
4. **Backlight minimum**: the mini-LED backlight goes almost dark below a few percent duty, so the lowest brightness step used to look like the screen turning off. Nonzero requests are mapped onto `[floor, 100%]`. Boot-arg `wex-bl-min=<permille>` sets the floor (default `30` = 3%, `0` disables).
5. **120 Hz**: see [120 Hz](#120-hz) below.
6. **HDR**: see [HDR](#hdr) below.
7. **90 Hz** (experimental): a 90 Hz detailed timing is added to the panel's EDID as the driver reads it. macOS currently does not offer it (see Known issues). `-wex-no-90hz` disables this.
8. A diagnostic hook records which timings macOS asks the driver to validate (`WEXBlade18ValidateLog` in the registry root).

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

### Optional boot-args

| Boot-arg | Effect |
|---|---|
| `wex-bl-min=<permille>` | Minimum backlight duty (default 30 = 3%, 0 = off) |
| `-wex-no-edp-hdr` | Don't send HDR / SDR static metadata to the internal panel |
| `-wex-no-90hz` | Don't add the 90 Hz timing to the EDID |

## 120 Hz

The panel's DPCD reports HBR2 (5.4 Gbit/s per lane) × 4 lanes as its maximum, so the usable link bandwidth is 17.28 Gbit/s (8b/10b). WhateverXe drives the panel at 10 bpc (30 bpp), because that is what the EDID asks for:

| Mode | 10 bpc | 8 bpc |
|---|---|---|
| 2560×1600 @ 60 Hz (293.76 MHz) | 8.8 Gbit/s ✅ | |
| 2560×1600 @ 120 Hz (587.52 MHz) | 17.6 Gbit/s ❌ | 14.1 Gbit/s ✅ |
| 2560×1600 @ 240 Hz (1175.04 MHz) | 35.3 Gbit/s ❌ | 28.2 Gbit/s ❌ (needs DSC) |

Two things went wrong on a runtime switch to 120 Hz:

1. Apple's TGL framebuffer asks AGDC to accept the link mode in `setupDisplayTiming`. AGDC rejected 120 Hz at 10 bpc, and on that failure `setupDisplayTiming` returns **without writing its output timing**.
2. `setDisplayMode` doesn't check for that and passes the uninitialized stack timing to `hwSetMode`. `SetupTimings` then computes `pixelClock / (htotal × vtotal)` with zeros, a **divide error kernel panic** (`SetupTimings + 0x159`, from WindowServer).

The patch tracks the sink's maximum link rate and lane count from the native DPCD reads, and before AGDC sees the timing it steps the RGB depth down (10 → 8 bpc) until the mode fits, like i915's bpp reduction. It also pre-fills `setupDisplayTiming`'s output with the request, so a rejected mode can no longer panic.

240 Hz needs DSC. Apple's TGL framebuffer contains DSC code (`validateDSCConfig`, `setupDSCEngineParams`), so this may be possible later.

## HDR

The panel's EDID has an HDR static metadata block (SDR + SMPTE ST 2084, max ≈ 1260 nits, max frame-average ≈ 600 nits, min ≈ 0.05 nits), so macOS shows the **High Dynamic Range** toggle.

Apple's driver only sends the HDR static metadata (DRM DIP) and VSC colorimetry SDPs from `LightUpDP` (external DisplayPort). `LightUpEDP` never calls `configureSDPsForHDMI`, so with the toggle on the panel stayed in SDR while macOS sent a PQ signal, which looked flat and washed out.

The patch hooks `hwSetMode(fb, path, timing)` for the internal panel:

- **HDR10 mode**: run `configureSDPsForHDMI` (HDR metadata with the ST 2084 EOTF, plus VSC colorimetry). The panel switches to HDR and looks correct.
- **SDR mode**: send a static metadata infoframe with the **SDR EOTF** (`enableDRMDIPforDP(…, 0)`). Just stopping the DIP leaves the panel in its last HDR state (oversaturated, brightness ignored), including after a reboot.

What still doesn't work: macOS reports **EDR headroom = 1** for this panel (`chrome://gpu` → "HDR relative maximum luminance: 1"), so Lightroom ("HDR is disabled on the OS or display"), Chrome / YouTube and other EDR apps don't render above SDR white. macOS treats the panel as a built-in `AppleBacklightDisplay`, and its EDR logic for built-in displays doesn't use the EDID HDR data. Adding Apple-style backlight calibration keys (`DisplayBacklight`, `DisplayLowestMeasured`, …) to the display override did not change it.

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

- **GPU hangs**: occasionally the render (RCS) ring hangs "in a batch buffer" (seen with VTDecoderXPCService, Chrome/Electron helpers and System Settings → Displays). macOS resets the GPU several times and WindowServer then hits its watchdog. This is a WhateverXe Metal issue, not the display patch; it seems more likely right after login when many apps open at once. Firefox/Zen hardware video decoding is better left off.
- **EDR headroom is 1**: HDR10 output works, but apps can't use HDR (see [HDR](#hdr)).
- **120 Hz runs at 8 bpc** (link bandwidth). Use 60 Hz for 10-bit work.
- **90 Hz** is in the EDID but macOS doesn't offer it. `/Library/Displays` EDID overrides don't reach this driver either, because the framebuffer reads the EDID itself.
- **240 Hz** needs DSC.
- The brightness steps are not perceptually even on the mini-LED panel (the PWM → luminance response is not linear).
- Lightroom only enables "Use GPU for display" (the driver reports 1536 MB, Lightroom wants 2 GB for image processing).
- Since WhateverXe 0.8.7 the Apple logo can look red/garbled at the handoff during boot, and there is a short white flash at shutdown.
- Sleep is still disabled.
