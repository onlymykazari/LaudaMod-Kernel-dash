# LaudaMod AnyKernel3 GKI 内核（Redmi Turbo 5 Max / dash · Linux 6.6.165 + SukiSU-Nova）

面向 **Redmi Turbo 5 Max / POCO X8 Pro Max (`dash`, MT6991)** LaudaMod Hybrid 移植包的 AnyKernel3 GKI 内核构建与打包仓库：

- **Linux 6.6.165 LTS（`android15-6.6-lts`）+ `dash` 专用稳定性补丁**：从原厂 `6.6.118` 升级至 `6.6.165`，合入 `0014`/`0022`（修复 `dash` 39-bit 4K 三级页表下 `modprobe` 与相机 DMA-BUF `vmap` 触发的 `set_swapper_pgd` 故障）、`0013`/`0016`–`0020` 全套 KABI 兼容补丁、`0003` `khugepaged` 优化与原生 BBR/FQ/ZRAM Zstd。
- **内核内置 SukiSU-Nova（GKI 模式）**：编译进 `boot` 分区的 `Image.lz4`（含 `preinit/runner.elf` 校验），与 LaudaMod ROM 升级彻底解耦——后续无论怎么升级系统（`flash.sh` 覆写 `init_boot` 但绝不碰 `boot`），Root 均不会丢失。
- **单包直刷兼容 LaudaMod `super.img`**：保留 `CONFIG_MODULE_SIG=y`（维持 `struct module` 布局 `module_layout=0x4e276f37`），关闭 `CONFIG_MODULE_SIG_PROTECT` / `CONFIG_MODULE_SIG_FORCE`，使 `super.img` 内预烘焙的 78 个国行签名 `system_dlkm` 模块直接加载不报 `EPERM`。
- **强门控防翻车**：使用精确同代 AOSP Clang 18 `r510928` 直接 `make` 编译；每次构建强制核对 **3,725 个原厂模块引用符号 CRC + 1,390 个 GKI 导出符号 CRC**（0 容错）以及 LZ4 Legacy 魔数（`02 21 4c 18`，MTK LK 必需）。

---

## 目录结构

| 路径 | 作用 |
|---|---|
| `scripts/build_dash_gki.sh` | 主构建脚本：Clang `r510928` + ACK `android15-6.6-lts` + 6.6.165 增量与 `dash` 补丁 + SukiSU-Nova + `verify_kmi.py` CRC 门控 + LZ4 Legacy 压缩 |
| `scripts/verify_kmi.py` | 核对 `Module.symvers` 与 `configs/dash-stock-kmi.tsv`（3,725 项）及 `configs/dash-gki-exports.tsv`（1,390 项）的精确 CRC |
| `scripts/verify_image.sh` | 静态核验 `Image.lz4`（LZ4 Legacy 魔数、版本串、`IKCONFIG` 中 `CONFIG_KSU=y` / `CONFIG_MODVERSIONS=y` / 关闭 `MODULE_SIG_PROTECT`） |
| `scripts/pack_ak3.sh` | 基于上游 `osm0sis/AnyKernel3` 叠入 `anykernel_overlay/` 打包 `.zip` + `.sha256` |
| `anykernel_overlay/` | 适配 `dash`（Boot Header v4、A/B、`split_boot` + `flash_boot`）的 `anykernel.sh` 与 `banner` |
| `configs/` | `laudamod_dash_6.6.fragment` 配置片段及 KMI CRC 基准表 |
| `patches/` | 6.6.165 合并、KABI 保活与 `dash` 页表/内存补丁（GPL-2.0） |
| `.github/workflows/build_dash_ak3_kernel.yml` | GitHub Actions 一键云端编译与打包工作流 |

---

## 一、云端编译与刷入

1. 独立内核仓库：https://github.com/onlymykazari/LaudaMod-Kernel-dash
2. 在 GitHub 仓库打开 **Actions → Build dash AnyKernel3 GKI Kernel (6.6.165 + SukiSU-Nova) → Run workflow**。
3. 产物位于每次运行的 **Artifacts**（`dash-ak3-6.6.165-android15-8-r2`），内含：
   - `LaudaMod-GKI-dash-6.6.165-android15-8-SukiSU-r2-*-AK3.zip`（TWRP / SukiSU 管理器 / 内核刷写器直接刷入）
   - `Image.lz4`、`kernel.config`、`kernel.release`、`build_report.txt`、`kmi_report.txt`
4. **刷前兜底**：保留国行原厂 `boot_a.img` 备份；若异常，进 fastboot 执行 `fastboot flash boot_a <国行boot_a.img> && fastboot reboot` 即可无损恢复，并进 TWRP 抓取 `/sys/fs/pstore/` 排查。

---

## 二、上游致谢与许可（GPL-2.0）

本项目遵守 **GPL-2.0**（见 `LICENSES/GPL-2.0`），核心内核补丁（`0003`、`0006`、`0013`–`0022`）、KMI 符号 CRC 基准表与 Direct-Make 工具链思路衍生自：
- [Hhz0823/t5max-kernel-drivers](https://github.com/Hhz0823/t5max-kernel-drivers)（GPL-2.0）
- [Android Common Kernel (`android15-6.6-lts`)](https://android.googlesource.com/kernel/common) & Linux 6.6.165
- [SukiSU-Nova](https://github.com/SukiSU-Nova/SukiSU-Nova)
- [osm0sis/AnyKernel3](https://github.com/osm0sis/AnyKernel3)
