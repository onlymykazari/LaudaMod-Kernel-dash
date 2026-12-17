# LaudaMod AnyKernel3 GKI 内核（Redmi Turbo 5 Max / dash · Linux 6.6.165 + SukiSU-Nova）

面向 **Redmi Turbo 5 Max / POCO X8 Pro Max (`dash`, MT6991)** 的 AnyKernel3 GKI 内核构建与打包仓库（已真机实测兼容 LaudaMod Hybrid EEA 移植包）。

> **参考与上游致谢（GPL-2.0）**
> 本项目并非从零造轮子，而是站在多个优秀开源项目之上的整合与适配——特此明确列出所有直接引用的上游成果：
> - **[Hhz0823/t5max-kernel-drivers](https://github.com/Hhz0823/t5max-kernel-drivers)**（GPL-2.0）：本仓库的核心内核工程底座直接参考并衍生自该项目，包括：
>   - `dash` 39-bit 4K 三级页表修复补丁（`0014-dash-vmap-pmd-check.patch`、`0022-arm64-module-tables.patch`）
>   - Linux `6.6.164 → 6.6.165` 增量合并与全套 `dash` KABI 兼容补丁（`0003`、`0006`、`0013`、`0015`–`0021`）
>   - `dash` 原厂模块 3,725 符号 CRC 基准表（`configs/dash-stock-kmi.tsv`）、1,390 GKI 导出基准表（`configs/dash-gki-exports.tsv`）及 `t5max_dash_6.6.fragment` 基础配置与 Direct-Make（AOSP Clang `r510928`）构建思路
> - **[SukiSU-Nova/SukiSU-Nova](https://github.com/SukiSU-Nova/SukiSU-Nova)**（GPL-2.0）：提供内置 GKI 模式内核级 Root 与 `preinit` 运行时支持
> - **[osm0sis/AnyKernel3](https://github.com/osm0sis/AnyKernel3)**（GPL-3.0，含 `master` 与 `arm64-tools` 分支）：提供面向 Boot Header v4 A/B GKI 机型的免解包 `super` 纯 `boot` 刷写框架与 64 位 `aarch64` 工具链
> - **[ravindu644/Droidspaces-OSS](https://github.com/ravindu644/Droidspaces-OSS)**（`nullptr-t-oss` 贡献的 SYSVIPC KABI 补丁与 GKI 容器配置指南）：提供面向 GKI 6.6 的 `task_struct` KABI 预留槽补丁（`0025-droidspaces-sysvipc-kabi.patch`）与原生 Linux 容器运行所需内核配置
> - **[Android Common Kernel (`android15-6.6-lts`)](https://android.googlesource.com/kernel/common)** & **[Linux 6.6.165](https://www.kernel.org/)**：上游 GKI 6.6 内核源码与稳定版安全更新

---

## 本仓库在此基础上的适配与改动

1. **内置 SukiSU-Nova（纯 GKI 模式）**：直接编译进 `boot` 分区的 `Image.lz4`（含 `make headers` + `preinit/runner.elf` 校验），与 ROM 升级解耦——刷入后可还原原版 `init_boot`，升级 LaudaMod 系统不掉 Root。
2. **适配 LaudaMod Hybrid 单包直刷**：保留 `CONFIG_MODULE_SIG=y`（维持 `struct module` 布局 `module_layout=0x4e276f37`），关闭 `CONFIG_MODULE_SIG_PROTECT` / `CONFIG_MODULE_SIG_FORCE`，使 `super.img` 中预烘焙的 78 个国行签名 `system_dlkm` 模块直接加载不报 `EPERM`，无需额外重打包 `super.img`。
3. **64 位 AnyKernel3 自动打包**：打包脚本强制叠加 `osm0sis/AnyKernel3` 的 `arm64-tools` 分支（MT6991 为纯 64 位处理器，无法执行 32 位 `magiskboot`/`busybox`），并校验 LZ4 Legacy 魔数（`02 21 4c 18`，MTK LK 必需）。
4. **全量 CRC 强门控**：CI 每次构建自动运行 `scripts/verify_kmi.py` 与 `scripts/verify_image.sh`，强制核对 **3,725 个原厂模块引用符号 + 1,390 个 GKI 导出符号的精确 CRC**（0 容错）。
5. **原生 Droidspaces-OSS 容器支持（`v1.1.0+`）**：通过 `0025-droidspaces-sysvipc-kabi.patch` 在不破坏 GKI KMI 的前提下开启 `SYSVIPC`、`POSIX_MQUEUE`、`IPC_NS`、`PID_NS`、`DEVTMPFS`（不自动接管宿主机 `/dev`）、`MACVLAN`、`NAT66` 及 UFW/Fail2Ban 防火墙支持（按 GKI 规范保持 `CFS_BANDWIDTH` 与 `CGROUP_PIDS` 关闭）。

---

## 版本号规范（SemVer）

从 `v1.1.0` 起统一采用独立语义化版本 `v<主>.<次>.<修>`（四处严格一致）：

- **`uname -r`**：`6.6.165-android15-8-laudamod-v1.1.0-4k`
- **GitHub Release Tag**：`v1.1.0`
- **AK3 刷机包名**：`LaudaMod-Kernel-dash-v1.1.0-6.6.165-SukiSU-AK3.zip`
- **AK3 横幅**：`LaudaMod Kernel v1.1.0 (6.6.165 / SukiSU-Nova) for dash`

*(注：首个真机验证版对应此前的 `v6.6.165-r2`；新增特性升次版本，小修复升修订号，跨大 KMI 如 6.12 升主版本。)*

---

## 适用范围

- **支持机型**：Redmi Turbo 5 Max（`dash` / `2602BRT18C`） / POCO X8 Pro Max（`dash_eea` / `dash_global` / `2602BPC18G`），需已解锁 Bootloader（或补丁 LK）。
- **已真机实测**：LaudaMod 4.0.7-r1（国行 HOS 4.0.4 底包 + EEA OS4.0.7.0 用户态）+ 双槽原版 `init_boot.img`（584/584 模块加载，WiFi/蓝牙/双卡/拍照/录像/指纹/音频/GNSS/纯 GKI SukiSU-Nova 全部正常）。
- **兼容底包条件**：`android15-6.6` KMI 第 8 代（`uname -r` 为 `6.6.*-android15-8-*`，4 KiB 页），包括国行 HyperOS 4（4.0.4/4.0.5 已静态核对 0 CRC 差异）、海外版 HyperOS 4 及同 KMI 类原生 ROM。
- **不包含**：配套显示/面板驱动（维持系统原生刷新率，不含 144 Hz 面板解锁；如需原生 144 Hz 请参见上游 [Hhz0823/t5max-kernel-drivers](https://github.com/Hhz0823/t5max-kernel-drivers)）。

---

## 目录结构

| 路径 | 作用 |
|---|---|
| `scripts/build_dash_gki.sh` | 主构建脚本：Clang `r510928` + ACK `android15-6.6-lts` + 6.6.165 增量与 `dash` 补丁 + SukiSU-Nova + `verify_kmi.py` CRC 门控 + LZ4 Legacy 压缩 |
| `scripts/verify_kmi.py` | 核对 `Module.symvers` 与 `configs/dash-stock-kmi.tsv`（3,725 项）及 `configs/dash-gki-exports.tsv`（1,390 项）的精确 CRC |
| `scripts/verify_image.sh` | 静态核验 `Image.lz4`（LZ4 Legacy 魔数、版本串、`IKCONFIG` 门控） |
| `scripts/pack_ak3.sh` | 拉取 `osm0sis/AnyKernel3`（`master` + `arm64-tools`）、叠入 `anykernel_overlay/` 并校验 64 位二进制后打包 `.zip` + `.sha256` |
| `anykernel_overlay/` | 适配 `dash`（Boot Header v4、A/B、`split_boot` + `flash_boot`）的 `anykernel.sh` 与 `banner` |
| `configs/` | `laudamod_dash_6.6.fragment` 配置片段及 KMI CRC 基准表（基准表源自 `Hhz0823/t5max-kernel-drivers`） |
| `patches/` | 6.6.165 合并、KABI 保活与 `dash` 页表/内存补丁（源自 `Hhz0823/t5max-kernel-drivers`，GPL-2.0） |
| `.github/workflows/build_dash_ak3_kernel.yml` | GitHub Actions 一键云端编译与打包工作流 |

---

## 云端编译与刷入

1. 独立仓库：https://github.com/onlymykazari/LaudaMod-Kernel-dash
2. 在 GitHub 打开 **Actions → Build dash AnyKernel3 GKI Kernel (6.6.165 + SukiSU-Nova) → Run workflow**，成品在 **Artifacts** 或 **Releases** 下载。
3. **刷入前务必备份当前 `boot` 分区**；使用 **KernelFlasher**（选中当前槽位 → Flash AK3 Zip）或 **TWRP / YARP** 直接刷入 `*-arm64-AK3.zip`。
4. 如遇异常，进 fastboot 刷回原厂 `boot` 备份即可无损恢复，并可进 TWRP 抓取 `/sys/fs/pstore/` 排查。

---

## 许可协议

本项目内核补丁与配置遵循 **GPL-2.0**（详见 `LICENSES/GPL-2.0`），并完整保留各上游项目的 SPDX 标识、版权声明与出处链接。
