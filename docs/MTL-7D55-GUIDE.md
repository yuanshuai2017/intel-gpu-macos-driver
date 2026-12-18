# Intel Meteor Lake (8086:7D55 / Xe-LPG 12.71) macOS 26 Tahoe 核显驱动指南

本分支（`mtl-7d55`）基于 `intel-gpu-macos-driver`（`lnl-130v`）针对 **Intel Core Ultra 100H/100U (Meteor Lake, Xe-LPG 12.70/12.71, Media 13.00, Display 14.00)** 进行完整适配与优化，并在 **HP ProBook 440 G11（Core Ultra 5 125H / Intel Arc Graphics `8086:7D55` rev `0x08` / `2560×1600@120Hz` eDP）+ macOS 26.7.3 Tahoe（Darwin 25.6.0）** 上通过实机验证。

---

## 一、已完成的适配与优化内容

1. **Meteor Lake 基础带起与 Metal 3 桌面加速**（`fae373e`、`595a3d7`）
   - 接入 `8086:7D40 / 7D45 / 7D55 / 7D60 / 7DD5`（由 `-intelxe_allow_mtl` 控制）。
   - 修复 MTL EU/L3 拓扑解码，并将 `HAS_NO_COMPRESSION_HINT` 限制为 Xe2+。
   - 达成 `Metal Support: Metal 3`、`2560×1600` HiDPI（`1280×800 @ 120Hz`）桌面加速。

2. **MTL 12.71 零挂起稳定性修复**（`405b218`）
   - 在 `xe_core.cpp:jobPost()` 将 `PC0_UNTYPED_DP_FLUSH` 仅限于 Xe2+，补充 `Wa_14016712196` 独立 `PC_DEPTH_FLUSH`。
   - 对齐 Linux `xe_wa.c` / `xe_tuning.c` 补齐 MTL 12.70/12.71 的 GT / Engine / LRC WAs 与 Tuning，清理 ADS 寄存器表并屏蔽 Xe2 专属 `adjustIdledlyAll`。
   - 修复 `NVMTLDevice.m:newHeapWithDescriptor:` 在 backend-lost 时的防 OOM 保护。
   - 实测 14,117+ GPU jobs / 5,000+ WindowServer 帧实现 `CAT=0 / GuC reset=0 / GT reset=0 / TDR=0 / page fault=0`。

3. **MTL 性能优化 + Media GT 13.00 硬解 + Display 14.00 硬件光标**（`c0e7201`、`7b62d9a`）
   - **解锁计算引擎 `CCS0`**：按 Linux `read_compute_fuses_from_dss()` 读取 `XEHP_GT_COMPUTE_DSS_ENABLE`（`0x9144`），并为 `>= 12.70` 启用 `GUC_WA_DUAL_QUEUE`。
   - **启用 `intelxe_surfvram=2` 快速合成**：修复 `XY_BLOCK_COPY_BLT` 的 MOCS 移位（MTL 为 `<< 22`，Xe2 为 `<< 24`）。
   - **开启 Media GT 13.00（`VCS0 / VCS2 / VECS0`）**：为 MTL 打开 `gVideoWanted = 1`，补齐 Media 13.00 `Wa_22016670082`（`XELPMP_SQCNT1`）并隔离 13.01+ 专属 WA，支持 H.264 / HEVC / AV1 / VP9 硬件解码。
   - **Display 14.00 原生硬件光标与 eDP AUX 背光探测**：在 `IntelXeFB` 中使用 `fIsIgfx` 统一支持 LNL 与 MTL 的 DDB 光标分配、sysmem 光标渲染与 DPCD AUX 背光探测。
   - 兼容 Xcode 16 / macOS 15 与 Xcode 26 / macOS 26 双环境编译 `NVMTLDriver`。

---

## 二、重装 macOS 后在 macOS 中直接编译与部署

### 1. 安装基础环境
先用安全版 EFI（`UEFIGraphicsFB=true`，启动参数含 `-intelxe_nofb -intelxe_noaccel`，`csr-active-config=AwgAAA==`）安装完 macOS 并进入桌面，然后：
1. 确认 SIP 的 Kext Signing 已关闭：
   ```sh
   csrutil status
   ```
2. 安装 Apple Command Line Tools（不要加 `sudo`）：
   ```sh
   xcode-select --install
   ```

### 2. 拉取本仓库并一键编译
```sh
git clone -b mtl-7d55 https://github.com/Zmr27732-png/intel-gpu-macos-driver.git
cd intel-gpu-macos-driver
sh tools/mtl-7d55/build_local_macos.sh
```
脚本会自动：
- 拉取 `external/MacKernelSDK`（如不存在）
- 按 `20261019` 固定版本下载并校验 GuC/HuC 固件（`bmg_guc_70.bin`、`bmg_huc.bin`、`mtl_guc_70.bin`、`lnl_guc_70.bin`）
- 编译最新的 `build/mtl-out/IntelXe.kext` 和 `build/mtl-out/IntelXeFB.kext`（约 20 秒）

### 3. 一键安装到 EFI + `/Library/Extensions` + 重建 AuxKC
如果 OpenCore EFI 挂载在 `/Volumes/1401/EFI`（或你自己的 EFI 挂载路径），直接执行：
```sh
sudo sh tools/mtl-7d55/build_local_macos.sh --install --efi /Volumes/1401/EFI
```
该命令会自动：
1. 备份原有 `EFI/OC/Kexts/IntelXe.kext` 与 `EFI/OC/config.plist`
2. 安装新编译的 `IntelXe.kext` 到 OpenCore `EFI/OC/Kexts/`
3. 安装新编译的 `IntelXeFB.kext` 到 `/Library/Extensions/` 并通过 `kmutil create -n aux` 重建 `AuxiliaryKernelExtensions.kc`
4. 将 `config.plist` 中的 `intelxe_surfvram=0` 切换为 `intelxe_surfvram=2` 并通过 `plutil -lint` 校验

> **首次重装提醒**：`/Library/Extensions/` 中的 `NMXAccel.kext`、`NMXAGDC.kext` 与 `/Library/GPUBundles/`（`NVMTLDriverLib.bundle`、`nvmtl`、`nvmtl-allow.txt`）仍需从你的 Runtime 安装包（或 GitHub Actions 构建产物 `macOS-Runtime.zip`）安装一次。

---

## 三、重启后验收与硬解验证

重启进入 Metal 3 桌面后，运行验收脚本：
```sh
sh tools/mtl-7d55/check_mtl_v2.sh
```
重点查看报告中的 4 项：
- `Metal Support: Metal 3`
- `CCS0` 已启用（`CCS mask 0x1`）
- `debug.intelxe.surfvram: 2`
- `media GT at bring-up: up` 且播放 H.264 / HEVC（QuickTime / IINA / Chrome）时 `VCS0` / `G2H media` 计数增长

> **关于 Hackintool / VideoProc 显示说明**：
> - Hackintool 检测的是旧版 `AppleIntelGVA`，Xe 架构不会在 Hackintool 里亮绿灯，属正常现象。
> - VideoToolbox 硬件解码器由 `NVMTLDriver` 在加载 Metal 后动态注册；实际播放器（QuickTime、IINA、Chrome、Edge、OBS）会自动走 `VCS0` 硬解。命令行检测工具可配合 `DYLD_INSERT_LIBRARIES=/Library/GPUBundles/nvmtl/libmtl_preload.dylib` 预加载 Metal 后再测。

---

## 四、应急启动参数（安全回退）

如测试新特性遇到任何问题，只需在 OpenCore `config.plist` 的 `boot-args` 中调整对应开关：
- **关闭 Media GT 13.00 硬解**：添加 `-intelxe_novideo`
- **关闭 `surfvram=2` 快速合成**：改为 `intelxe_surfvram=0`
- **临时退回安全无加速模式**：添加 `-intelxe_nofb -intelxe_noaccel` 并启用 `UEFIGraphicsFB.kext`