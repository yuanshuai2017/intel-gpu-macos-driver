# intel-gpu-macos-driver (`lnl-130v-typec-display` — Intel Lunar Lake / Arc 130V & 140V + Type-C External Display)

**English** · [简体中文](README.zh-CN.md) · [Türkçe (Upstream)](README.tr.md)

> [!IMPORTANT]
> **Lunar Lake (`Xe2_LPG`) Fork of [`yusufklncc/intel-gpu-macos-driver`](https://github.com/yusufklncc/intel-gpu-macos-driver).**  
> This branch (`lnl-130v-typec-display`, branched off `lnl-130v` @ `d2f86de`) adds **generic Lunar Lake Display 20.00 Type-C DP Alt Mode external display support (Pipe B + C20 PHY + PICA/FIA, dual 120 Hz zero-copy flips, HiDPI, Pipe B hardware cursor, hot-plug/unplug, and plugged-in cold boot)** on top of the daily-usable **macOS 26 Tahoe** Arc 130V/140V stack (Metal acceleration, 2.8K 120 Hz eDP OLED + backlight, Media GT 20.00 HW video decode/encode, S0 Deep Idle + Display DC9 + PCI D3hot, and `HybridPM`), while preserving 100% compatibility with upstream Battlemage (`BMG-G21` / `BMG-G31`, `tools/parity/devices.py` = `0 problem(s)`).

---

## Supported Hardware on `lnl-130v`

| GPU / Platform | PCI IDs | Status | Notes |
| --- | --- | --- | --- |
| **Intel Arc 130V** (Core Ultra 5 200V, Lunar Lake `Xe2_LPG 20.04`) | `8086:64a0` (`6420`/`64b0`) | ✅ **Verified Daily Driver** | Tested on H3C MegaBook 14 (Core Ultra 5 228V, 32 GB LPDDR5X-8533, 2880×1800 @ 120 Hz eDP OLED, macOS 26.7.3 Tahoe) |
| **Intel Arc 140V** (Core Ultra 7/9 200V, Lunar Lake `Xe2_LPG 20.04`) | `8086:64a0` (`6420`/`64b0`) | 🟡 **Same Silicon / Drop-in** | Identical die, PCI ID, GuC/HuC/GSC firmware, and `HybridPM` (`0xBD`) — 8 Xe2 cores + higher clocks; untested on physical 140V hardware (reports welcome!) |
| **Intel Arc B580 / B570 / Pro B60 / Pro B50** (Battlemage `BMG-G21`) | `8086:e20b/e20c/e211/e212` | ✅ **Preserved (Upstream)** | All upstream BMG paths preserved untouched; generic `NVMTLDriver` fixes also benefit BMG |

> **Not supported by this branch**: Arrow Lake-H (`Arc 130T / 140T`, Core Ultra 200H) and Meteor Lake (`Core Ultra 100H`) use older Xe-LPG (`12.70 / 12.74`) graphics, not Xe2.

---

## What This Branch Adds (Highlights)

### 1. Lunar Lake GPU Core (`IntelXe.kext` — M2, M3, M4)
- **Integrated Unified-Memory Backend (`-intelxe_allow_lnl`)**: System-memory page tables/LRCs, LMEMBAR stolen DSM manager, 32-entry Xe2 PAT, LNL L3 tuning, `clflushopt` + wired system-BO pool with `movnti` zeroing, and `XeProbe` GSM noise tolerance.
- **System-Memory Flat-CCS (`intelxe_sys_flat_ccs=2`)**: Boot-time hardware self-test (`XY_CTRL_SURF_COPY_BLT` + `MI_FLUSH_DW_CCS` + PAT 12 round-trip), async Flat-CCS clearing across 16 rotating VA slots, and sandbox-safe `INTELXE_SURFACE_FENCE_QUERY_IGPU_CCS` IOUserClient query so Seatbelt-sandboxed GPU processes (Chromium/Electron/Edge GPU Helper, Safari `com.apple.WebKit.GPU`) also use compressed private render targets when `sysctlbyname("debug.*")` returns `EPERM`.
- **Unified-Memory Cross-Process `surfvram` + Shared Tile4 Flat-CCS (`intelxe_surfvram=2`, `debug.intelxe.surfvram_ccs=1`)**: Zero-copy shared IOSurface backings in system memory with WindowServer GuC HIGH-priority promotion and **hardware Xe2 Tile4 + Flat-CCS compression** (`I915_FORMAT_MOD_4_TILED_LNL_CCS`, PAT 12, `XY_BLOCK_COPY_BLT` transparent decompress/compress on CPU page-off/page-on, sandbox-safe IOUserClient `OPT_IN_SV_CCS` / `QUERY_SV_CCS` handshake — **no Mesa rebuild required**, **100% `T4C` coverage** across WindowServer, Electron/Chromium, Edge, and Safari; `+28%–43%` effective bandwidth on 6× 4K compositing, `0` pixel errors, runtime `debug.intelxe.surfvram_ccs=0` / boot-arg `-intelxe_nosurfvramccs` kill-switches).

### 2. Media GT 20.00 Hardware Decode & Encode (`IntelXe.kext` — M5)
- **VCS0 + HuC `9.4.13` + GSC `cv104.1.0` + Media C6 / Powergating**: Automatic cold-boot loading & dual authentication (GSCCS0 + PXP 4.3), unlocking Media GT **1200 MHz** full clock and hardware **H.264 / HEVC / AV1 / VP9 decode** + **H.264 / HEVC / AV1 encode** via VideoToolbox; enables `VCS0` HCP/MFXVDENC powergating (`POWERGATE_ENABLE=0x1a`) on Media 20.00 (**96–99% Media C6 residency**).
- **Zero-Artifact Video (`vcs_flush_ccs=7`, `SCRATCH3_LBCF=0x20000`)**: Eliminates bottom-edge Flat-CCS sparkles in hardware-decoded video streams.
- **Measured**: `vtencq` HEVC VBR HW encode + decode at **`108.8 fps`** (60/60 bit-exact); smooth 4K60 AVC/AV1 playback in Edge/Chrome.

### 3. Display 20.00 (`IntelXeFB.kext` — Adopt-Only eDP OLED/LCD)
- **Zero-Copy Page Flips & HiDPI**: Adopts BIOS GOP framebuffer, Xe2_LPD AUX EDID (`0x16fa10` + PICA power well), DSC 60/120 Hz LRR, 16:10 HiDPI scaling (`intelxefb_hidpi=1`), and 10-bit hardware Pipe Gamma (`nmxgamma=1`).
- **Hardware Cursor Plane**: Native Display 20.00 hardware cursor plane (eliminates software cursor overhead).
- **Native macOS OLED/LCD Backlight (`x^2.2` Gamma Curve)**: eDP DPCD AUX brightness control with a pure-integer 65-entry `x^2.2` perceptual LUT (`debug.intelxefb_bl_gamma=1`, runtime A/B toggle) and redundant AUX write skipping (`2082` host tests passing).
- **Display 20.00 Power Saving (`xe2lpd_dmc.bin v2.29` + DC6 + eDP PSR1 + Dynamic Idle VBLANK Masking)**: Embeds `xe2lpd_dmc.bin`, powers down unused UEFI-lit power wells (`PW_D/PW_C/PW_B/PW_2`, `CTL2: 0xfc0f -> 0x0c03`), and enables **DC6** (`debug.intelxefb_dc=2`) + **eDP PSR1 link-off** (`debug.intelxefb_psr=2`) + dynamic idle `PIPE_VBLANK` masking by default (`-intelxefb_nodmc` / `-intelxefb_nopsr` kill-switches); cuts static desktop package power from **`8.9–11.7 W`** down to **`4.0 W`** (`GT 0.0 W`, `54 °C`, 847 DC5/DC6 cycles over 1h soak, 0 errors).

### 3b. Lunar Lake Type-C External Display (`-intelxefb_pipeb nmxheads=1`) — **New in `lnl-130v-typec-display`**
- **Generic Display 20.00 (`Xe2_LPD`) Type-C DP Alt Mode Bring-Up (`IntelXeFB.kext` + `IntelXeLink` + `IntelXeDisplayPlan`)**:
  - Full TCSS/IOM/FIA Type-C DP Alt Mode handshake (safe-mode DFLEXDPPMS / Pin Assignment D 2-lane DP + USB 3.1 on docks and Pin C/E 4-lane DP on direct Type-C→DP cables), **C20 PHY MsgBus PLL & VDR programming**, PICA hotplug IRQ (`PICAINTERRUPT_IIR` / `XELPDP_PORT_HOTPLUG_CTL`), `PW_2` + `PW_B` power-well management, and per-pipe Display 20.00 DDB / SAGV watermark planning (`318/318` host `plan_test` checks).
  - Supports **seamless runtime refresh-rate switching** (e.g. `2560×1440 @ 60 Hz` HBR2×2 ↔ `120 Hz` HBR3×2) via `IOFBTimingRange` / `IOFBScalerInfo` / `pipeBSwitchTiming()`, plus **Apple Retina HiDPI scaled modes** (`1920×1080@2x` / `3840×2160 @ 120 Hz` verified on `G72 Max`).
  - **Plugged-In Cold Boot & Hot-Plug/Unplug Verified**: Reclaims native built-in eDP transcoder geometry when UEFI GOP clones a smaller external display onto Pipe A (`adoptFirmwareMode()`), cleanly shuts down UEFI-lit Pipe B & stale firmware `PORT_CLOCK_CTL` PLLs before bring-up, and handles runtime hot-unplug / hot-replug without disrupting USB dock devices or the built-in OLED.
- **Full Hardware-Accelerated Dual-Head Pipeline (`IntelXeFB.kext` + `IntelXe.kext` + `NMXAccel.kext` + `NVMTLDriver`)**:
  - **Pipe B Hardware VBLANK IRQ & Zero-Copy Scan-Out Flips**: Dedicated Pipe B GGTT slots (`0xD0000000..0xDBFFFFFF`, 6 × 32 MB), `DE_PIPE_IIR(1)` hardware VBLANK delivery (`240/240` callbacks in 2.0 s = exact `120.00 Hz` on both heads), per-head `NMXAccel` scan-out tracking (`gNmxScan[16]`, `gNmxPresented[32]`), and 100% Phase 4 zero-readback engagement (`0` late/aborted/refused flips).
  - **Pipe B Native 256×256 ARGB Hardware Cursor (`0xDC000000`)**: Dedicated 32-block cursor DDB + LNL sysmem DMA backing + HiDPI coordinate/bilinear scaling on `IntelXeFramebufferPipe`, eliminating full-screen GPU re-composites on mouse movement.
  - **Universal One-Key Multi-Display HiDPI (`release/templates/hidpi.sh`)**: Upgraded upstream's single-head `hidpi.sh` to enumerate **all** connected displays (`IntelXeFramebuffer` + `IntelXeFramebufferPipe`), read each head's real `IOFBScalerInfo` max (`4096×2400` / `5120×2880`), compute accurate `target-default-ppmm` for 16:10 / 16:9 / 21:9 panels, automatically detect & patch CTA-861 HDMI-TV (`IOFBtv`) EDIDs into clean RGB-only EDIDs (rescuing high-Hz DTDs, idempotent on re-runs), and provide a `one-key-hidpi`-style `--menu` interactive UI while remaining 100% compatible with `IntelXe Manager` (`--status`/`--on`/`--off`).
  - **Multi-Head `surfvram` & Scaled HiDPI Fixes**:
    - `IntelXe` `svFrameBytes()` now scans **all active `IntelXeFramebuffer` heads** (including `IntelXeFramebufferPipe`) and takes the minimum connected frame size with 50 ms hot-plug refresh, plus `NMXAccel` enforces strict `surfvram` / scan-out mutual exclusion — preventing smaller external monitor composites (e.g. `2560×1440` next to `2880×1800`) from entering `surfvram` and causing stuck-frame flips.
    - `NVMTLDriver` expands `NVMTL_SCANOUT_SLOTS` (`6 -> 12`) with 60 s idle TTL and fixes `g_ws_surf` from 64-slot direct-mapped (`id % 64`) to a 128-slot write-tracked table so client window surfaces (`sid % 64 == 1, 8, ...`) can no longer evict WindowServer's `3840×2160` scaled HiDPI intermediates and trigger synchronous GPU flush stalls.

### 4. `NVMTLDriver` Unified-Memory, Anti-Flicker & UI Animation Optimizations
- **Multi-Window Anti-Flicker (`nvmtl_isync_list`)**: Removes the 8-surface implicit IOSurface fence cap per command buffer (64 inline slots + dynamic overflow), fixing Electron/Chromium background flicker under `surfvram=2`.
- **Launchpad & Dock Animation Smoothness**:
  - `nvmtl_fo_partition`: Axis-aligned quad-batch fast path + 16-triangle SSE2 super-box hierarchy + division-free `nsh==1` (**6.7×–10.1×** faster on CoreAnimation quad grids, **2.4×** faster on curved genie warp meshes; verified on 20,009 host tests + 220,619 upstream `fetchorder_check` pairs).
  - `nvmtl_privpark`: Extended to recycle **mipmapped (`1..16` levels)**, depth, and MSAA private render targets (eliminates Tahoe Liquid Glass `create_variable_blur_mip_surface` per-frame BO/CCS/TLB churn).
- **Edge 158+ & Safari (`WebKit.GPU`) Sandbox Support**:
  - Automatic `XDG_RUNTIME_DIR` fallback + expanded `NVMTL_SURFIMP_SLOTS` (`16 -> 48`).
  - VideoToolbox codec loading via `nvmtl_companion()` (resolves `<bundle>/Contents/Frameworks/nvmtl/` first) + `@loader_path`-rewritten decoder libraries packaged by one-command `user/tools/install-safari-ssv.sh`, enabling **Safari Metal + 4K Vulkan Video direct HW decode (`0 CPU copy`, `0 errors`)**; caches sandbox denials for `/dev/null` and `debug.intelxe.sys_flat_ccs` to eliminate kernel log spam.
- **Shader Translator (`libnvmtl_translate.dylib` / `metal2vulkan`) WebGL2 Shadow-Map Fix**:
  - Recognizes 1-element `byval([1 x ptr addrspace(2)])` `array<sampler, 1>` parameters as `ParamBinding::SamplerArray` and preserves `splat (...)` constant arguments during helper inlining, fixing ANGLE Metal WebGL2 Three.js `PCFShadowMap` (`air.sample_compare_depth_2d.f32`) context-loss failures.

### 5. `HybridPM.kext` & CI
- **Lunar Lake (`0xBD`) Hybrid CPU Scaling**: Enables full P-core turbo (4.0+ GHz) with `_rdmsr_carefully` guards.
- **GitHub Actions CI**: Pins `linux-firmware 20261019`, fetches LNL GuC/HuC/GSC, runs `devices.py` + all 9 host unit test suites, and packages `EFI-Kexts.zip` + `macOS-Runtime.zip` (including the prebuilt `safari-ssv/` one-command installer and `SHA256SUMS.txt`).

---

## Real Hardware Benchmarks (Arc 130V, macOS 26.7.3 Tahoe)

| Metric | Measured Result |
| --- | --- |
| Compute (`clbench` FP32 / `mtl_tests` copy BW) | **1880 GFLOPS** / **128.8 GB/s** |
| Browser (`Edge` MotionMark 1.3.1) | **1335.81 @ 90 fps** (±1.92%) |
| Desktop Window Drag (2880×1800 @ 120 Hz OLED) | **~111.4 FPS** (2.43× over unaccelerated `surfvram=0`) |
| Shared IOSurface Tile4 + Flat-CCS (`4_TILED_LNL_CCS`) | **100% live Tile4 `T4C` coverage** (incl. sandboxed Electron/Edge/Safari); **+28%–43%** 6× 4K compositing BW (`57.9–62.0` vs `43.3–45.2 GB/s`), **0** pixel errors |
| Video (`vtencq` HEVC VBR HW Encode + Decode) | **108.8 fps** (60/60 ok, 1200 MHz Media GT) |
| Idle Power (DMC v2.29 + DC6 + PSR1 link-off) | **4.0 W** (`IA 0.4 W / GT 0.0 W`, **54 °C**; down from `8.9–11.7 W`) |
| Dual-Display Type-C DP Alt Mode (`2880×1800@120Hz` + `G72 Max` `2560×1440@120Hz` / `1920×1080 HiDPI`) | **120.00 Hz HW VBLANK on both heads** (`240/240` in 2s), **100% Phase 4 zero-readback**, **HW cursor on both heads**, `0` late/aborted flips, hot-plug & plugged-in cold boot verified |
| Stability (Extended Daily Use) | `CAT errors: 0` · `page faults: 0` · `bans: 0` · `TDR: 0` |

---

## Quick Install & OpenCore Requirements (Lunar Lake)

1. **OpenCore `EFI/OC/Kexts/`** (inject via `config.plist -> Kernel -> Add`):
   - `IntelXe.kext` (standalone IOKit kext)
   - `HybridPM.kext` (must load **after** `Lilu.kext`)
   - **Disable `WhateverGreen.kext`** (`Enabled = false`), and do **not** inject `AAPL,ig-platform-id` / `device-id` under `DeviceProperties`.
2. **Required `config.plist` settings**:
   - `boot-args`:
     ```text
     idlehalt=0 tlbto_us=0 -intelxe_allow_lnl amfi_get_out_of_my_way=0x1 -nmxkeepmetal nmxgamma=1 intelxefb_hidpi=1 intelxe_surfvram=2 intelxe_sys_flat_ccs=2 -intelxefb_pipeb nmxheads=1
     ```
     *(Add `-intelxefb_pipeb nmxheads=1` to enable Type-C external display + dual-head Metal acceleration.)*
   - `csr-active-config`: `03080000` (Data) · `SecureBootModel`: `Disabled`
   - `Kernel -> Quirks`: `DisableIoMapper = true`, `ProvideCurrentCpuInfo = true`, `AppleXcpmCfgLock = true`
3. **macOS System Extensions (`/Library/Extensions/` + AuxKC)** *(do NOT put in OpenCore EFI)*:
   - Install `IntelXeFB.kext`, `NMXAccel.kext`, `NMXAGDC.kext` into `/Library/Extensions/` and rebuild AuxKC (`sudo kmutil install --update-all --force`).
4. **macOS Userspace GPU Bundle (`/Library/GPUBundles/`)**:
   - Install `NVMTLDriverLib.bundle` (with the latest `NVMTLDriver` ad-hoc signed via `codesign -f -s -`) and `/Library/GPUBundles/nvmtl/*` (`libvulkan_intel.dylib`, `intel_icd.json`, `libintelxeav1dec.dylib`, `libintelxevenc.dylib`, `libavcodec.63.dylib`, `libavutil.61.dylib`).
   - Reboot so `WindowServer` reloads the new `NVMTLDriver`.
   - **First-boot shader cache note**: On the very first boot after a fresh install (or after upgrading `libnvmtl_translate.dylib`), `WindowServer` cold-compiles macOS 26 Tahoe QuartzCore / Liquid Glass shaders into `spvcache` (~3–5 minutes of elevated `WindowServer` CPU); let it finish once — all subsequent boots and daily use hit the disk cache instantly.
5. **(Optional) One-Command Safari Metal & 4K Hardware Video Decode**:
   - After installing `/Library/GPUBundles/`, run one command from the extracted `macOS-Runtime` folder and reboot (no Xcode CLT required; revert cleanly anytime with `--uninstall`):
     ```bash
     sudo ./safari-ssv/install-safari-ssv.sh --apply
     ```
     *(Re-run once after any macOS OTA update that replaces the sealed system snapshot.)*

---

## Known Limitations on Lunar Lake

- **S0 Deep Idle Sleep / Wake with External Display**: Built-in eDP S0 Deep Idle + Display 20.00 DC9 + `GFX0` PCI D3hot (`~1.0 W`, `99.6%` S0i2.1) is verified; sleep/wake regression with a Type-C external monitor connected is pending validation.
- **Safari GPU Acceleration & 4K HW Decode (Supported via Optional One-Command SSV Install)**: Because `com.apple.WebKit.GPU` blocks `file-map-executable` under `/Library/GPUBundles`, run `sudo ./safari-ssv/install-safari-ssv.sh --apply` to install the self-contained `NVMTLDriver.bundle` (with `@loader_path` decoder libs) into the system volume snapshot (re-run after macOS OTA updates). Edge/Chrome/Firefox/Electron work out of the box without SSV.
- **External Type-C HDMI Monitors Reporting `IOFBtv` (CTA-861)**: Some HDMI monitors connected through a Type-C dock advertise YCbCr/HDMI CTA-861 blocks that make macOS classify the display as a TV (`kDisplayModeTelevisionFlag`) and hide Retina HiDPI modes; overriding `IODisplayEDID` with a clean 128-byte RGB-only EDID (preserving native 60/120 Hz DTDs) + `scale-resolutions` unlocks full Apple Retina HiDPI.
- **CLI `ffmpeg` First-Session VideoToolbox**: Because VideoToolbox copies its registry before loading Metal on the first call, pure CLI tools (`ffmpeg` / VideoProc probes) need a tiny `MTLCreateSystemDefaultDevice()` preload dylib via `DYLD_INSERT_LIBRARIES`. GUI apps (OBS, QuickTime, Edge, IINA) work automatically.

---

## Upstream README (Original Battlemage Project)

> Everything below is the original upstream README from [`yusufklncc/intel-gpu-macos-driver`](https://github.com/yusufklncc/intel-gpu-macos-driver).

# intel-gpu-macos-driver

**English** · [Türkçe](README.tr.md)

> [!NOTE]
> **Built with AI.** This project is developed with AI assistance. The code in this repository (the kernel driver, the
> changes to nullmoth and Mesa, the tools and the documentation) was written by Anthropic's **Claude Opus 5.5** model at
> the **High** effort level, under the direction of the maintainer, who tests every build on the real hardware.
> Third-party code it builds on (nullmoth, Mesa, Linux, FFmpeg) keeps its original authors.

**A Metal driver that runs Intel Arc graphics cards on macOS.** It brings the GPU up the way Linux's `xe` driver does,
runs Mesa's Vulkan driver (ANV) on top of it, and implements Metal on Vulkan, so WindowServer, Metal apps and games,
and VideoToolbox video run on the Intel card. Today it runs on the **Arc B580** on **macOS 26 Tahoe** (x86_64,
OpenCore); the **Arc B570**, the same chip, is supported but untested by us.

<p align="center">
  <img src="docs/images/about-this-mac.png" width="27%" alt="About This Mac showing the Intel Arc B580 with 12 GB">
  <img src="docs/images/desktop.png" width="71%" alt="The macOS desktop composited on the Arc B580">
</p>

| | On the Arc B580 (macOS 26.7.1) |
|---|---|
| Desktop | composited on the GPU, 165 fps window dragging on a 180 Hz monitor, VRR, optional HiDPI modes |
| Geekbench 7 | Metal **95.7k** · OpenCL **85.5k** (0.1.4; 86% / 79% of the same card's Vulkan / OpenCL scores on Windows) |
| Video | H.264 / HEVC / AV1 / VP9 decode bit-exact and faster than Windows up to 4K; H.264 / HEVC / AV1 encode |
| Vulkan CTS | 3.15 M cases, no hangs: 1.77 M pass, 84 fail |

> [!WARNING]
> **Experimental.** Two cards are supported (B580, B570), and only the B580 is tested, on one machine. Installing needs relaxed system security
> (SIP and AMFI settings, unsigned kexts), and a bad build can stop the Mac at boot. Keep a USB stick with a working
> OpenCore EFI before you try it. Releases are not signed by Apple and come without support; from 0.1.4 each release's
> list of checksums is signed with the project's own key, which IntelXe Manager checks before it installs a download.

## Will it run on my Mac?

| | Supported | Notes |
|---|---|---|
| GPU | Intel Arc **B580** (8086:E20B); Arc **B570** (8086:E20C) from 0.1.4; Arc **Pro B60** (8086:E211) and **Pro B50** (8086:E212) from the next release | the B570, Pro B60 and Pro B50 are untested: reports welcome; the Arc **Pro B70** (8086:E223, BMG-G31) starts only with the tester boot-arg `-intelxe_allow_g31`; other Intel GPUs: see [Project status](#project-status); nothing is claimed before it runs |
| macOS | **26 Tahoe** (tested on 26.7.1; a tester runs 0.1.4 on 26.7.3, issue #3); 15 Sequoia (built from the same sources, not re-tested since the move to Tahoe) | x86_64 only |
| Machine | a PC with OpenCore (tested: Z790, i7-14700K) | Above 4G decoding and Resizable BAR on |
| Monitor | one DisplayPort monitor on the card | a second monitor is not supported yet |
| Apple Silicon | no | Apple Silicon Macs cannot take a PCIe GPU |

**Testers wanted.** Only the B580 has run this driver. The B570, Pro B60 and Pro B50 are the same BMG-G21 chip and use
the same code; the driver reads their VRAM and BAR sizes from the card. If you have one, run the install as usual and
open an issue with the report from `tools/report/`, even when everything works. The Pro B70 (BMG-G31) is a different
chip: its kernel bring-up can be tried with the boot-arg `-intelxe_allow_g31` (no Metal yet). What a tester checks, step
by step: [DESIGN-platforms.md, "How to enable another BMG card"](docs/design/DESIGN-platforms.md#how-to-enable-another-bmg-card).

## Install

You prepare everything from Windows, Linux or macOS; no Mac is needed. The full guide is
[`release/README-INSTALL.md`](release/README-INSTALL.md) (also in each package). In short:

1. Install macOS with a plain OpenCore EFI ([Dortania's guide](https://dortania.github.io/OpenCore-Install-Guide/); the
   test machine's configuration without its serial numbers is in [`efi/sample-z790/`](efi/sample-z790/)).
   The installer runs on the card's firmware output, without acceleration; no integrated GPU is needed.
2. In `config.plist`: SIP, the AMFI boot-arg, two quirks and `ReconnectGraphicsOnConnect = false` (otherwise
   OpenCore's RELEASE build panics the boot). On Windows, **IntelXe Manager for Windows** makes these changes for you
   (see step 4).
3. On macOS: the **IntelXe Manager** app from [Releases](../../releases) downloads the package for your version and
   installs it, or run `sudo ./install.sh --apply` from the package yourself. Either checks your setup first, backs up
   what it replaces and can undo the install.
4. In the EFI: `IntelXe.kext` and an ACPI table with your card's path, then reboot with the monitor on the card. The
   app's EFI page or `efi.sh` does it from macOS on the PC (it adapts the table to your card's ACPI path, and on a
   12th-14th gen hybrid Intel CPU adds `HybridPM.kext` below Lilu). From Windows, **IntelXe Manager for Windows**
   (`IntelXeManager-VERSION-win-x64.zip`, new in 0.1.5; [`windows/`](windows/README.md)) does it in the EFI you choose,
   showing each plan before it changes anything; `IntelXe-EFI.ps1` (in `-efi.zip`) is the scripted way. All of them
   make the same changes from one set of rules (`efi-rules.json`), back up the EFI first and change only what the
   driver needs. The Windows app is not code-signed: Windows names it an unknown publisher, so check its SHA-256
   against the release's list (`README-INSTALL.md`, *On Windows*); it asks for administrator rights only for disks (an
   EFI partition, a USB stick).

The IntelXe Manager app's setup assistant walks through these steps from a fresh macOS install to a tested driver;
[`docs/QUICKSTART.md`](docs/QUICKSTART.md) is that way on one page.

Starting from a Windows PC with the card in it? [`docs/WINDOWS-GUIDE.md`](docs/WINDOWS-GUIDE.md) goes step by step
with IntelXe Manager for Windows (0.1.5): check the PC, the BIOS settings, an OpenCore EFI built for the PC, the macOS
installer stick, the install, then the driver.

Later releases install over the old one from the app's Driver page.

To build everything yourself, see [Building from source](#building-from-source).

## What works

- **Desktop:** WindowServer composites on the GPU with real page flips; transparency, blur and animations are
  accelerated. One monitor over DisplayPort, all of its modes and refresh rates, VRR, optional HiDPI modes (display scaling at full refresh rate), hardware cursor, sleep and wake.
- **Metal:** apps, Chrome and games; the Metal 3 feature set including ray tracing (acceleration structures, ray
  queries, curves) through Mesa's `intel-rt`. Translated shaders are cached on disk and survive reboots and driver
  updates.
- **OpenGL and OpenCL** through Apple's GL-over-Metal and OpenCL-over-Metal (the default). OpenGL also runs through
  Mesa's Zink for applications that open their context with GLFW/EGL (LWJGL 3 games such as Minecraft): the optional
  `-zink-gl.zip` ([`zink-gl/`](zink-gl/README.md)). Experimental: native CGL/NSOpenGL apps through Zink, one app at a
  time (`cglzink-app.sh`; GZDoom MAP01 uncapped ~1910 fps against ~1600 on Apple's OpenGL), or all of them at once
  with a switch that is off by default (`zink-gl/install.sh --global-gl on`, or the app's Zink page with its list of
  applications; on the B580 Chess drew through Zink while Apple's own apps, Safari and Electron apps stayed out).
- **Vulkan for games (experimental, not yet tried with Wine on the hardware):** the optional `-vulkan.zip`
  ([`vulkan/`](vulkan/README.md)) gives Wine's DXVK (Direct3D 8-11) and vkd3d-proton (Direct3D 12) the driver's Vulkan
  (ANV) directly instead of MoltenVK -> Metal, one game at a time (`intelxe-vk run wine game.exe`); a helper installs
  DXVK and vkd3d-proton into a Wine prefix and restores it.
- **Safari** on the GPU with the optional copy of the driver on the system volume (Safari's GPU
  process may only load code from there); desktop widgets and the Dock's icons on the GPU. **WebGPU** in Safari: the
  webgpu-samples (compute, particles, shadows, deferred rendering, render bundles, bitonic sort) and three.js pages
  draw, and the regression sweep of 41 WebGPU features passes 40 (the 41st, `timestamp-query`, WebKit does not offer
  on Intel GPUs).
- **Video:** VideoToolbox decoders for H.264, HEVC, AV1 and VP9, and encoders for H.264, HEVC and AV1, all on the GPU,
  for QuickTime, OBS, HandBrake and ffmpeg's `videotoolbox` encoders.
- **GPU recovery:** a hung job resets only its engine; the desktop keeps running.
- **Hybrid Intel CPUs (12th-14th gen; Arrow Lake desktop, measured by a contributor):** the optional `HybridPM.kext` (a Lilu plugin, [`kernel/HybridPM/`](kernel/HybridPM/README.md))
  lets macOS run their P-cores at full clock; the driver's CPU work per command buffer, and so the GPU, gets faster.
- **IntelXe Manager:** a setup assistant, install and undo, the EFI changes, Safari on the GPU, Zink (with the list of
  applications for the every-OpenGL-application switch), HiDPI, GPU tests, a Monitor page (clock, temperature, power,
  frames and how full the CPU-visible 1 GB window is) with a menu bar item, and diagnostics reports. It installs a
  release it downloads only when the release's signature checks out.

<p align="center">
  <img src="docs/images/manager-overview.png" width="32%" alt="IntelXe Manager: the Overview page with the driver working">
  <img src="docs/images/manager-monitor.png" width="32%" alt="IntelXe Manager: the Monitor page with clock, temperature, power, video memory and the CPU-visible window">
  <img src="docs/images/manager-zink.png" width="32%" alt="IntelXe Manager: the Zink page with the switch for every OpenGL application and its list">
</p>
<p align="center">
  <img src="docs/images/safari-webgpu.png" width="80%" alt="Safari's WebGPU on the Arc B580: the webgpu-samples Deferred Rendering sample">
</p>

*IntelXe Manager's Overview, Monitor and Zink pages, and Safari's WebGPU drawing the Deferred Rendering sample on the
B580.*

### Known issues

- Only 1 GB of the card's 12 GB is CPU-visible (macOS cannot map a larger BAR). The driver keeps that window for what
  needs it and puts background processes' buffers in system memory; many GPU-heavy apps at once can still fill it.
- Without the system-volume copy Safari runs on macOS's software path, where some elements with CSS colour filters
  are not drawn (a CoreGraphics problem without a Metal device; the install guide has the workaround).
- The first seconds after login are still less smooth than later. 0.1.3 halved WindowServer's work there (it kept no
  compiled shaders before: Mesa turned its disk cache off in WindowServer); the first login after an install compiles
  them once.
- After a restart, the login screen shows a light grey band behind "Your password is required to log in".
- The GuC low-latency hint (it keeps the GPU clock up while an app's work runs) is off by default since 0.1.4: with it,
  the first heavy run after a long idle ended in a GPU fault (`MEMORY_CAT_ERROR`, cause still open) in 3 of 6 tests.
  Off costs some speed: with it on, an earlier test build scored Metal 97.7k and OpenCL 90.1k–92.5k, and Geekbench's
  Background Blur and Super Resolution depend on the GPU clock. Opt in on the app's *Power and app* page (*Fast GPU
  response for apps*) or with `/Library/GPUBundles/NVMTLDriver.low-latency`.
- Direct submission (faster job start, the 97.2k / 92.9k below) is opt-in until it has run longer unattended:
  `sudo sysctl debug.intelxe.direct=1`, until the next restart.
- Command-line tools whose first Metal use is a VideoToolbox encode (ffmpeg) do not see our encoders in their first
  session; apps that bring Metal up first (OBS, QuickTime, HandBrake) do.

## Compared with Windows

The same card in the same machine, Intel's Windows driver against this driver
([full tables](docs/devices/b580.md)):

| | Windows | macOS (this driver) |
|---|---|---|
| Geekbench 7 GPU | Vulkan 111 056 · OpenCL 108 544 | Metal 95.7k · OpenCL 85.5k (97.2k / 92.9k with the opt-in direct submission) |
| Video decode up to 4K | reference | bit-exact and faster |
| Encode quality against Intel QSV (BD-rate) | reference | better for HEVC and AV1; H.264 within 1.5% |
| Minecraft Java 1.21.1, Sodium + Iris + BSL (HIGH), windowed, same spot | 214–218 fps (Intel's OpenGL) | 197–205 fps (Zink) |
| The same without a shader pack | 700–1000 fps | 1400–1500 fps (Zink) |

## How it works

```
 apps / WindowServer (Metal, Core Animation, OpenGL-over-Metal, OpenCL-over-Metal)
        │
 NVMTLDriver.bundle ── Metal driver plugin (nullmoth, modified)            nullmoth/plugin
        │   └── libnvmtl_translate ── AIR → SPIR-V shader translator        nullmoth/translator
        │
 Mesa ANV (libvulkan_intel.dylib) ── Vulkan + Vulkan Video, xe backend      mesa/  (+ user/xemac)
        │   xemac: xe uAPI over an IOUserClient instead of /dev/dri
        ▼
 NMXAccel.kext ── IOAccelerator for WindowServer; hands out the xe client   nullmoth/kexts/NVRM/accel
 NMXAGDC.kext  ── AppleGraphicsDeviceControl (display pipe for IOPresentment) nullmoth/kexts/NVRMAGDC
        │
 IntelXeFB.kext ── IOFramebuffer: modes, EDID, link training, VRR, flips    kernel/IntelXeFB
        │
 IntelXe.kext ── GPU core: GuC/HuC, GGTT/PPGTT, VRAM, engines, xe uAPI      kernel/IntelXe
        ▼
 Intel GPU (today: Arc B580 / B570, BMG-G21: graphics 20.01, media 13.01, display 14.01)
```

From the hardware up:
- **IntelXe.kext** brings the GPU up the way Linux `xe` does (GuC submission on every engine, SLPC power management,
  HuC, VRAM, page tables, GPU reset recovery) and offers the same xe uAPI that Mesa's ANV already speaks. Hardware
  knowledge is organised per IP version, as in `xe`.
- **IntelXeFB** drives the display.
- **NMXAccel and NMXAGDC** give WindowServer the accelerator and display-pipe services it expects from a GPU.
- **The Metal plugin** implements Metal on Vulkan and translates Metal's AIR shaders to SPIR-V.

The Metal plugin, the shader translator and the two NMX kexts come from
[nullmoth](https://github.com/nullmoth/nvidia-macos-driver), a Metal driver for NVIDIA cards, adapted here to Intel
(`nullmoth/CHANGES.md`).

## Project status

The goal is Intel GPUs on macOS in general; the B580 is today's development card. The table shows, per platform, what
Intel's own Linux stack offers (read from source only) and our status: 🟩 works, verified on the named card ·
🟨 same code path, untested on that platform · ⬜ not yet · — not offered by Intel either. Evidence per cell:
[docs/PLATFORMS.md](docs/PLATFORMS.md).

![Intel GPU platforms](docs/parity/svg/platforms.svg)

Code-level progress against Linux `xe` (measured, not estimated): [docs/parity](docs/parity/README.md);
its history: [docs/parity/HISTORY.md](docs/parity/HISTORY.md); next steps: [docs/ROADMAP.md](docs/ROADMAP.md).

![xe uAPI coverage](docs/parity/svg/uapi.svg)

## Building from source

| Path | Contents |
|---|---|
| `kernel/IntelXe/` | GPU kext and `build.py` (builds both kexts); `uapi/` |
| `kernel/IntelXeFB/` | display kext |
| `kernel/HybridPM/` | optional CPU power-management fix for hybrid Intel CPUs (Lilu plugin) and `hpmstat` |
| `nullmoth/` | Metal plugin, translator, NMXAccel, NMXAGDC; `build/build-intelxe.sh` |
| `mesa/` | Mesa changes: `intelxe.diff` on upstream `f01e9b07a91` (`apply.sh`, `configure.sh`), and the same changes as a patch series |
| `user/` | `xemac` (user side of the uAPI), tests and tools |
| `videotoolbox/` | VideoToolbox decoder and encoders; `ffmpeg/` (patches and configure line of the shared FFmpeg libraries) |
| `release/` | the installer and install guide of the release packages (`templates/`, filled in by `package.sh`) |
| `app/` | the IntelXe Manager app |
| `zink-gl/` | the optional Zink OpenGL package; `cgl/`: native OpenGL apps through Zink (experimental) |
| `vulkan/` | the optional native Vulkan provider for Wine/DXVK/vkd3d-proton and `intelxe-vk` (experimental) |
| `windows/` | IntelXe Manager for Windows (`app/`, WinUI 3, C#) and `IntelXe-EFI.ps1`, the EFI tools for Windows |
| `tools/` | diagnostics reports (`report/`), `clbench`, the parity tables |
| `firmware/` | `fetch.sh` for the GuC/HuC firmware |
| `efi/` | OpenCore notes and `SSDT-ARCOFF.dsl` |
| `docs/` | measurements (`devices/b580.md`), platform table, roadmap, licensing, design notes |

Order: `firmware/fetch.sh` → `kernel/IntelXe/build.py` (MacKernelSDK) → Mesa (`mesa/README.md`) →
`nullmoth/build/build-intelxe.sh` with `ANV_DYLIB` set → the codecs (`videotoolbox/README.md`). Each script states what
it needs at its top.

## Versioning

Releases follow [Semantic Versioning](https://semver.org) in its 0.x form until the driver is ready for daily use
(1.0.0): a new feature, a new macOS version or a new GPU raises the minor number (0.2.0); fixes alone raise the patch
number (0.1.1). A change that needs manual steps when updating (an EFI change, renamed boot-args) comes with upgrade
steps in the release notes. Packages, the GitHub tag and `install.sh` carry the release number; a kext or the Metal
driver carries the number of the release that last rebuilt it (0.1.1 changed only the guide, the docs and the
packaging; 0.1.2 rebuilt everything; 0.1.3 rebuilt IntelXeFB and NMXAGDC; 0.1.4 rebuilt IntelXe, IntelXeFB, NMXAccel
and the Metal driver).

## Philosophy

- **Faithful to Linux and Mesa.** The kernel driver follows Linux `xe` and i915 display (GuC ABI, LRC layouts,
  workarounds, SLPC, page tables, DP link training, C20 PHY); each function names the Linux code it comes from. Mesa's
  ANV runs essentially unchanged and talks to the kernel through the real xe uAPI.
- **Proper fixes, not workarounds.** A fix goes where Linux or Mesa would put it; stopgaps are listed and replaced.
- **Modular per GPU generation.** Hardware knowledge is organised by IP version, so later generations are modules,
  not conditionals.

## FAQ

**Is this an official Intel or Apple driver?** No. It is an independent project, not affiliated with Intel, Apple or
NullMoth Systems.

**Will my Arc A-series card, another B-series card or integrated graphics work?** Not yet, except the Arc B570
(supported from 0.1.4, not tested by us). Only the B580 and the B570 are supported; the
[status table](#project-status) shows how much of the code the others share with them. The kext already describes the
other families the way Linux `xe_pci.c` does and refuses them at start with one log line;
[DESIGN-platforms.md](docs/design/DESIGN-platforms.md) lists what each one still needs.

**Is it safe?** It changes how your Mac boots and runs with relaxed security. Keep a bootable USB EFI, and use
`./install.sh --undo` to go back.

**Why is it called IntelXe?** The driver targets Intel's Xe GPUs, like the Linux `xe` driver it follows. Earlier
private builds were called B580.

## Reporting a problem

Open an issue with the bug template. `tools/report/` collects the logs it asks for and removes serial numbers, UUIDs,
MAC addresses and user names first; please do not post raw system reports. If macOS does not start, turn on boot
logging in the EFI (the apps' EFI pages, `efi.sh --bootlog-apply`, `IntelXe-EFI.ps1 -Plan bootlog`); the report
(`--boot-logs`, `-BootLogs`) then collects OpenCore's logs and the panics it saved.

## Licence

- **Our code:** MIT (`LICENSE`).
- **PolyForm Noncommercial 1.0.0:** `nullmoth/` and `kernel/IntelXeFB/IntelXeFB.cpp`.
- **LGPL-3.0-or-later:** `nullmoth/translator/`.
- **GuC/HuC firmware:** Intel's `LICENSE.xe`; not in the repository (`firmware/fetch.sh` downloads it), built into
  `IntelXe.kext` in the release packages.

The repository and the release packages are for **noncommercial use**. Details: `docs/LICENSING.md` and `NOTICE`.

## Credits

- [nullmoth](https://github.com/nullmoth/nvidia-macos-driver) (NullMoth Systems): the Metal plugin, the AIR to SPIR-V
  translator and the accelerator kexts this stack is built on.
- [metal2vulkan](https://github.com/steelbrain/metal2vulkan) by Anees Iqbal: the translator nullmoth's is based on.
- Linux `xe` and i915 (Intel), which the kernel driver follows; [Mesa](https://mesa3d.org) ANV, the Vulkan driver.
- Emil J. Tywoniak ([widlarizer/mesa](https://github.com/widlarizer/mesa)): the Xe2 VDEnc work in `mesa/xe2-venc/`.
- FFmpeg: the Vulkan video code the VideoToolbox codecs use.

Intel, Arc, Apple, macOS and Metal are trademarks of their owners.
