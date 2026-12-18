# intel-gpu-macos-driver（`lnl-130v` — Intel Lunar Lake / Arc 130V & 140V 核显驱动）

[English](README.md) · **简体中文** · [Türkçe (上游)](README.tr.md)

> [!IMPORTANT]
> 本分支（`lnl-130v`）基于上游 [`yusufklncc/intel-gpu-macos-driver`](https://github.com/yusufklncc/intel-gpu-macos-driver)（Battlemage 独显驱动 `0.1.7`）二次开发，专门针对 **Intel Lunar Lake 集成核显（Core Ultra 200V：Arc 130V / Arc 140V，Xe2_LPG `20.04`）** 完成 macOS 26 Tahoe 全栈适配与实机调优，同时保持上游 **Arc B580 / B570 / Pro B50 / Pro B60（BMG-G21/G31）** 代码路径 100% 兼容（`tools/parity/devices.py` = `0 problem(s)`）。

---

## 支持的硬件

| 显卡 / 平台 | PCI ID | 状态 | 说明 |
| --- | --- | --- | --- |
| **Intel Arc 130V**（Core Ultra 5 200V，Lunar Lake `Xe2_LPG 20.04`） | `8086:64a0`（含 `6420` / `64b0`） | ✅ **实机日常可用** | 实测机型：H3C MegaBook 14（Core Ultra 5 228V，32 GB LPDDR5X-8533，2880×1800 @ 120 Hz eDP OLED，macOS 26.7.3 Tahoe） |
| **Intel Arc 140V**（Core Ultra 7/9 200V，Lunar Lake `Xe2_LPG 20.04`） | `8086:64a0`（含 `6420` / `64b0`） | 🟡 **同硅片可直接通用** | 与 130V 同一颗硅片、同 PCI ID、同 GuC/HuC/GSC 固件与 `HybridPM`（`0xBD`），仅多 1 组 Xe2 核心与更高频率，欢迎 140V 机型反馈实测报告 |
| **Intel Arc B580 / B570 / Pro B60 / Pro B50**（Battlemage `BMG-G21`） | `8086:e20b/e20c/e211/e212` | ✅ **保持上游完整支持** | 未改动 BMG 路径，且本分支对 `NVMTLDriver` 的多项通用修复与优化同样惠及独显 |

> **避坑提示**：名字相近的 **Arc 130T / 140T**（Arrow Lake-H，Core Ultra 200H）和 **Core Ultra 100H**（Meteor Lake）属于上一代 Xe-LPG（`12.70 / 12.74`）架构，**不适用**本分支。

---

## 本分支核心改动一览

### 1. Lunar Lake 内核驱动与统一内存（`IntelXe.kext` — M2 / M3 / M4）
- **集成核显统一内存模型（`-intelxe_allow_lnl`）**：系统内存页表与 LRC、LMEMBAR Stolen DSM 管理、32 项 Xe2 PAT、LNL L3 调优、`clflushopt` + `movnti` 零化常驻系统 BO 池、以及 `XeProbe` 容忍集成核显未初始化 GSM 噪声。
- **系统内存 Flat-CCS 压缩（`intelxe_sys_flat_ccs=2`）**：开机硬件自检（`XY_CTRL_SURF_COPY_BLT` + `MI_FLUSH_DW_CCS` + PAT 12 压缩回环校验）、16 槽轮转 VA 异步清零，并通过沙盒安全的 `INTELXE_SURFACE_FENCE_QUERY_IGPU_CCS` IOUserClient 查询，使 Seatbelt 沙盒 GPU 进程（Electron / Edge / Chrome / Safari `WebKit.GPU`）在 `sysctlbyname("debug.*")` 返回 `EPERM` 时也能正常启用私有渲染目标 Flat-CCS 压缩。
- **跨进程零拷贝 `surfvram` 与共享 Tile4 + Flat-CCS 硬件压缩（`intelxe_surfvram=2`、`debug.intelxe.surfvram_ccs=1`）**：在无独立 VRAM 的统一内存核显上打通 `IOSurface` 零拷贝共享、`WindowServer` GuC HIGH 优先级与 **跨进程 Xe2 Tile4 + Flat-CCS 压缩**（`I915_FORMAT_MOD_4_TILED_LNL_CCS` + PAT 12，`XY_BLOCK_COPY_BLT` 透明解压/压缩 CPU page-off/page-on；沙盒安全的 IOUserClient `OPT_IN_SV_CCS` / `QUERY_SV_CCS` 握手，**无需重编 Mesa**，全桌面 Electron/Edge/Chrome/Safari 实时 Tile4 达到 **100% `T4C` 覆盖**，6 层 4K 合成有效带宽提升 **`+28%–43%`**，像素 0 误差；支持运行期 `debug.intelxe.surfvram_ccs=0` 与启动项 `-intelxe_nosurfvramccs` 开关）。

### 2. Media GT 20.00 全格式视频硬解与硬编（`IntelXe.kext` — M5）
- **VCS0 + HuC `9.4.13` + GSC `cv104.1.0` + Media C6 / 电源门控**：冷启动自动加载并完成 GSCCS0 + PXP 4.3 双重认证，解除 800 MHz 限制解锁 **1200 MHz 满频**；为 Media 20.00 启用 `VCS0` HCP/MFXVDENC 硬件电源门控（`POWERGATE_ENABLE=0x1a`），实测 Media C6 驻留率 **96–99%**。
- **VideoToolbox 全链路加速**：支持 **H.264 / HEVC / AV1 / VP9 硬件解码** 与 **H.264 / HEVC / AV1 硬件编码**；通过 `vcs_flush_ccs=7` 与 `SCRATCH3_LBCF=0x20000` 根治硬件解码画面底部 Flat-CCS 花点。
- **实测成绩**：`vtencq` HEVC VBR 硬编 + 硬解达 **`108.8 fps`**（60/60 比特精确通过），Edge 播放 B 站 4K60 AVC/AV1 流畅无花点。

### 3. Display 20.00 内屏显示与背光（`IntelXeFB.kext`）
- **2.8K 120Hz OLED 与零拷贝翻页**：接管 BIOS GOP 帧缓冲，实现系统内存零拷贝硬件翻页、Xe2_LPD AUX EDID 读取（`0x16fa10` + PICA 电源域）、DSC 60/120 Hz LRR、16:10 HiDPI 缩放（`intelxefb_hidpi=1`）及 10-bit 硬件 Pipe Gamma（`nmxgamma=1`）。
- **硬件光标平面**：启用 Display 20.00 原生硬件光标，降低桌面合成 CPU 开销。
- **macOS 原生 OLED/LCD 背光与 `x^2.2` 感知曲线**：通过 eDP DPCD AUX 控制亮度，内置纯整数 65 点 `x^2.2` 感知 LUT（`debug.intelxefb_bl_gamma=1`，支持运行期实时切换 A/B 对比）并跳过冗余 AUX 写入（解决低亮度第一格刺眼与高亮度段无感问题，2082 项单测全过）。
- **Display 20.00 全套省电状态机（DMC v2.29 + DC6 + eDP PSR1 + 空闲 VBLANK 屏蔽）**：内嵌 `xe2lpd_dmc.bin`（`v2.29`），开机自动关闭 UEFI 残留的无用电源域（`PW_2 / PW_B / PW_C`，`CTL2: 0xfc0f -> 0x0c03`），默认开启 **DC6**（`debug.intelxefb_dc=2`）、**eDP PSR1 link-off**（`debug.intelxefb_psr=2`）与空闲 VBLANK 动态屏蔽（支持 `-intelxefb_nodmc` / `-intelxefb_nopsr` 开关）；实测静屏封装功耗从 **`8.9–11.7 W`** 降至 **`4.0 W`**（`GT 0.0 W`，`54 °C`，1 小时实测 847 次 DC5/DC6 切换、0 报错）。

### 4. `NVMTLDriver` 桌面防闪屏与动画流畅度优化
- **Electron / Chromium 多窗口闪屏根治（`nvmtl_isync_list`）**：突破单命令缓冲区 8 个共享 `IOSurface` 围栏上限（64 槽内联 + 动态堆扩容），解决 `surfvram=2` 下切换窗口时背景应用（Antigravity、QQ、网易云等）动效区闪屏。
- **启动台（Launchpad）与 Dock 最小化/复原动画大幅提速**：
  - `nvmtl_fo_partition`：新增轴对齐四边形网格快速路径 + 16-tri SSE2 超包围盒 + 无除法 `nsh==1` 早退（CoreAnimation 四边形网格提速 **6.7×–10.1×**，Dock 神奇效果曲面网格提速 **2.4×**；通过 20,009 本地测试 + 上游 `fetchorder_check` 220,619 随机对 0 误判）。
  - `nvmtl_privpark`：扩展支持 **多级 mipmap（`1..16` 级）**、深度缓冲与 MSAA 私有渲染目标复用，消除 Tahoe 毛玻璃每帧 BO 分配 / CCS 清零 / VM 解绑 / TLB 刷新抖动。
- **Edge 158+ 与 Safari (`WebKit.GPU`) 沙盒完整支持**：
  - 补充 `XDG_RUNTIME_DIR` 兜底与扩容 `NVMTL_SURFIMP_SLOTS`（`16 -> 48`）。
  - VideoToolbox 硬解动态库改为经 `nvmtl_companion()` 优先解析 SSV bundle 内的 `Contents/Frameworks/nvmtl/`，配合打包进 SSV 的 `@loader_path` 解码库与一键脚本 `user/tools/install-safari-ssv.sh`，实测 Safari **4K H.264 Vulkan Video 直解 + 零 CPU 拷贝（`VCS0` 硬解、0 错误）**；并缓存沙盒内 `/dev/null` 与 `debug.intelxe.sys_flat_ccs` 拒绝状态，消除日志刷屏。
- **着色器翻译器（`libnvmtl_translate.dylib` / `metal2vulkan`）WebGL2 阴影修复**：
  - 补全 1 元素 `byval([1 x ptr addrspace(2)])` `array<sampler, 1>` 的 `SamplerArray` 识别，并修复 helper 内联时丢失 `splat (...)` 常量关键字的问题，彻底解决 ANGLE Metal 下 Three.js `PCFShadowMap`（`air.sample_compare_depth_2d.f32`）触发 `GL_CONTEXT_LOST_KHR` 导致 3D 画面空白的缺陷。

### 5. `HybridPM.kext` 与 GitHub Actions CI
- **Lunar Lake (`0xBD`) 混合核调频**：`HybridPM.kext` 支持 4P + 4 LP-E 核（`_rdmsr_carefully` 保护），P 核可正常睿频至 4.0+ GHz。
- **自动化构建（`.github/workflows/build-kext.yml`）**：锁定 `linux-firmware 20261019` 拉取全套 LNL 固件（GuC + HuC + GSC），自动运行 `devices.py` 与全部 9 组宿主机单测，打包 `EFI-Kexts.zip` + `macOS-Runtime.zip`（内含预构建 `safari-ssv/` 一键安装包与 `SHA256SUMS.txt`）。

---

## 实机性能与稳定性数据（Arc 130V · macOS 26.7.3 Tahoe）

| 项目 | 实测结果 |
| --- | --- |
| 计算与显存带宽（`clbench` FP32 / `mtl_tests`） | **1880 GFLOPS** / **128.8 GB/s** |
| 浏览器图形（Edge MotionMark 1.3.1） | **1335.81 @ 90 fps**（±1.92%） |
| 桌面窗口拖动（2880×1800 @ 120 Hz OLED） | **~111.4 FPS**（较关闭 `surfvram` 提升 2.43×） |
| 跨进程共享 Tile4 + Flat-CCS（`4_TILED_LNL_CCS`） | 全桌面 **100% 实时 Tile4 `T4C` 覆盖**（含沙盒 Electron/Edge/Safari）；6×4K 合成带宽 **`+28%–43%`**（`57.9–62.0` vs `43.3–45.2 GB/s`），像素 **0** 误差 |
| 视频硬件编解码（`vtencq` HEVC VBR） | **108.8 fps**（60/60 通过，Media GT 1200 MHz 满频） |
| 静屏待机功耗（DMC v2.29 + DC6 + PSR1 link-off） | **4.0 W**（`IA 0.4 W / GT 0.0 W`，**54 °C**；较优化前 `8.9–11.7 W` 降幅 >55%） |
| 长时间日常运行健康度 | `CAT errors: 0` · `page faults: 0` · `bans: 0` · `TDR: 0` |

---

## 安装与 OpenCore 配置指南

> [!WARNING]
> **实验性驱动**：安装前请务必准备好可用的备用引导 U 盘。切勿将 `IntelXeFB.kext`、`NMXAccel.kext`、`NMXAGDC.kext` 放进 OpenCore `EFI/OC/Kexts/`，它们必须装在 macOS 系统的 `/Library/Extensions/` 下重建 AuxKC。

### 1. OpenCore `EFI/OC/Kexts/`（通过 `config.plist -> Kernel -> Add` 注入）
- 放入并启用 **`IntelXe.kext`**（纯 IOKit 驱动，不依赖 Lilu）
- 放入并启用 **`HybridPM.kext`**（需排在 `Lilu.kext` **之后**）
- **禁用 `WhateverGreen.kext`**（`Enabled = false`），且 **`DeviceProperties` 不要注入核显 `AAPL,ig-platform-id` / `device-id` 仿冒**

### 2. `config.plist` 关键配置
- **`NVRAM -> Add -> 7C436110-AB2A-4BBB-A880-FE41995C9F82`**：
  - `boot-args`（String）必须包含：
    ```text
    idlehalt=0 tlbto_us=0 -intelxe_allow_lnl amfi_get_out_of_my_way=0x1 -nmxkeepmetal nmxgamma=1 intelxefb_hidpi=1 intelxe_surfvram=2 intelxe_sys_flat_ccs=2
    ```
    > **切勿删除 `idlehalt=0`**（Lunar Lake 稳定运行必需）。
  - `csr-active-config`（Data）：`03080000`
- **`Misc -> Security`**：`SecureBootModel = Disabled`
- **`Kernel -> Quirks`**：`DisableIoMapper = true`、`ProvideCurrentCpuInfo = true`、`AppleXcpmCfgLock = true`

### 3. macOS 系统扩展与用户态组件
1. 将 **`IntelXeFB.kext`**、**`NMXAccel.kext`**、**`NMXAGDC.kext`** 安装至 `/Library/Extensions/` 并重建 AuxKC：
   ```bash
   sudo kmutil install --update-all --force
   ```
2. 将 **`NVMTLDriverLib.bundle`**（内含最新版 `NVMTLDriver`，执行 `sudo codesign -f -s - /Library/GPUBundles/NVMTLDriverLib.bundle`）及 **`nvmtl/`**（`libvulkan_intel.dylib`、`intel_icd.json`、`libintelxeav1dec.dylib`、`libintelxevenc.dylib`、`libavcodec.63.dylib`、`libavutil.61.dylib`）安装至 `/Library/GPUBundles/`。
3. **重启系统**（让 `WindowServer` 重新加载新版 `NVMTLDriver`）。
   > **首次开机提示**：新机器第一次安装驱动（或升级 `libnvmtl_translate.dylib`）后首次进桌面，`WindowServer` 需要在后台把 macOS 26 Tahoe 的 QuartzCore / Liquid Glass 着色器一次性冷编译进 `spvcache`（轻薄本 12 W 功耗墙下约需 3–5 分钟，期间 Dock/桌面会短暂偏卡，属正常现象）；编译完成后以后重启和日常使用均直接命中磁盘缓存，立刻恢复丝滑。
4. **（可选）一键启用 Safari Metal 与 4K 硬件视频解码**：
   完成上述 `/Library/GPUBundles` 安装后，在解压出的 `macOS-Runtime` 目录内运行一条命令并重启即可（无需 Xcode CLT；回滚用 `--uninstall`）：
   ```bash
   sudo ./safari-ssv/install-safari-ssv.sh --apply
   ```
   > 每次 macOS 系统 OTA 更新还原系统卷快照后，重新执行一遍上述命令即可恢复 Safari 加速。

---

## 已知限制与待做项

- **整机 S3 睡眠唤醒**：息屏唤醒（`pmset displaysleepnow`）**100% 正常**（含 OLED 亮度恢复）；整机深度睡眠暂未适配（Lunar Lake 轻薄本默认 S0ix Modern Standby，且 `IntelXe::gpuResume()` 仍需补齐 LNL GSC/HuC/1200 MHz 重载与 Flat-CCS 休眠保存恢复）。
- **Safari 硬件加速（已支持，需可选 SSV 一键安装）**：因 `com.apple.WebKit.GPU` 沙盒禁止 `mmap` `/Library/GPUBundles`，需运行 `sudo ./safari-ssv/install-safari-ssv.sh --apply` 将自包含 `NVMTLDriver.bundle`（含解码库）封入系统卷快照；实测 Safari Metal 渲染与 4K `VCS0` 硬解零拷贝均正常（macOS 系统更新后需重跑一次；Edge / Chrome / Firefox / Electron 应用无需 SSV 开箱即用）。
- **Type-C 外接显示**：外接显示（Xe2_LPD C10/C20 PHY + PICA/FIA 完整 modeset）尚未实现。
- **纯命令行 `ffmpeg` / VideoProc 首帧探测**：因 macOS 15/26 封锁第三方 `/Library/Video/Plug-Ins` 签名，编解码器在 `NVMTLDriver` 加载时动态注册；纯 CLI 进程首帧需用 `DYLD_INSERT_LIBRARIES` 预加载调用 `MTLCreateSystemDefaultDevice()` 的小 dylib，带界面的 OBS / QuickTime / Edge / IINA 均自动生效。

---

## 致谢与协议

- 衷心感谢上游项目 [**yusufklncc/intel-gpu-macos-driver**](https://github.com/yusufklncc/intel-gpu-macos-driver)、[**nullmoth**](https://github.com/nullmoth/nvidia-macos-driver)、**Mesa ANV**、**Linux `xe` driver**、**FFmpeg** 与 **Acidanthera（OpenCore / Lilu / MacKernelSDK）**。
- 本仓库延续上游开源协议与固件分发条款（见 `LICENSE`、`firmware/LICENSE.xe`、`firmware/LICENSE.i915`）。
