# LaudaMod AnyKernel3 GKI 内核构建套件（Redmi Turbo 5 Max / dash）

本目录提供适配 **Redmi Turbo 5 Max / POCO X8 Pro Max (`dash`, MT6991)** 的 AnyKernel3 打包模板与 GitHub Actions 自动编译流程，目标与主项目的 Hybrid 移植包相互配合：

- **内核内置 SukiSU-Ultra（GKI 模式）**：编译进 `boot` 分区里的 `Image.lz4`，不再依赖修补 `init_boot.img`——后续无论怎么升级 LaudaMod ROM（`flash.sh` 会覆写 `init_boot` 但绝不碰 `boot`），Root 均不会丢失。
- **解耦国行原厂内核并持续更新**：基于 Google 官方 `common-android15-6.6` LTS（与 `dash` 实测的 `module_layout=0x4e276f37` 同 KMI），定期在 GitHub Actions 点击触发即可跟进 6.6 LTS 安全补丁。
- **兼容 LaudaMod 内置国行 `dlkm`**：关闭 `CONFIG_MODULE_SIG_PROTECT` / `CONFIG_MODULE_SIG_FORCE`，避免自编译密钥拒载 `super.img` 中 78 个小米签名的国行 `system_dlkm` 模块（`EPERM`），同时保持 `CONFIG_MODVERSIONS=y` 与 `CONFIG_CFI_CLANG=y`。
- **LZ4 Legacy 强门控**：MTK LK 引导要求内核镜像为 LZ4 Legacy 格式（魔数 `02 21 4c 18`），打包脚本会自动校验/转换，杜绝标准 LZ4 帧（`04 22 4d 18`）导致无法启动。

---

## 目录结构

| 路径 | 作用 |
|---|---|
| `kernel_ak3/anykernel_overlay/anykernel.sh` | 针对 `dash`（Boot Header v4、A/B、`boot` 无 ramdisk）的 AnyKernel3 脚本，走 `split_boot` + `flash_boot` 只替换内核 |
| `kernel_ak3/anykernel_overlay/banner` | 刷机界面提示横幅 |
| `kernel_ak3/scripts/configure_kernel.sh` | 在 AOSP `common-android15-6.6` 源码中集成 SukiSU-Ultra、修改 `gki_defconfig`、去 `-dirty`、放行 Kleaf 严格门控 |
| `kernel_ak3/scripts/verify_image.sh` | 对编出的 `Image` / `Image.lz4` 做静态前置检查（LZ4 Legacy 魔数、KMI 版本、`CONFIG_KSU=y`、关闭 `MODULE_SIG_PROTECT`） |
| `kernel_ak3/scripts/pack_ak3.sh` | 拉取上游 `osm0sis/AnyKernel3`、覆写 `anykernel_overlay/`、转为 LZ4 Legacy 并打成可刷 `.zip` + `.sha256` |
| `.github/workflows/build_dash_ak3_kernel.yml` | GitHub Actions 一键云端编译与打包工作流 |

---

## 一、在 GitHub Actions 一键编译

1. 将当前仓库推送到 GitHub（或将 `kernel_ak3/` 与 `.github/workflows/build_dash_ak3_kernel.yml` 复制到独立的内核仓库）。
2. 打开 GitHub 仓库 → **Actions** → 选择 **Build dash AnyKernel3 GKI Kernel (SukiSU-Ultra)** → 点击 **Run workflow**。
3. 常用参数建议：
   - `kernel_branch`：保持默认 `common-android15-6.6`
   - `sukisu_branch`：保持默认 `main`（如果 SukiSU-Ultra 后续换了分支名，改这里或填 `sukisu_setup_url` 即可）
   - `lto_mode`：首次测试推荐 `none`（与国行/EEA 原厂 `CONFIG_LTO_NONE=y` 一致，CI 编译最快且内存占用低）
   - `enable_kpm`：首次联调建议 `false`，确认能正常开机且无线/音频/相机无误后再按需开启
   - `release_tag`：自定义标签，如 `r1`
4. 编译完成后，在 Actions 的 **Artifacts** 下载产物，内含：
   - `LaudaMod-GKI-dash-...-AK3.zip`（卡刷/内核管理器直刷包）
   - `Image.lz4`（原始内核，便于本地做 ABI 审计）
   - `build_report.txt`（编译校验报告）

---

## 二、上真机前的本地复核与首刷兜底

### 1. 本地复核（可选但推荐）
把下载的 `Image.lz4` 放回本机，用仓库自带的静态审计工具核对一遍（或直接在真机上备好国行 `boot_a.img`）：

```bash
bash kernel_ak3/scripts/verify_image.sh /path/to/Image.lz4
```

也可以把 `Image.lz4` 塞进测试 `boot.img` 后跑 `tools/audit_kernel_abi.py` 对比 `work/device_QOOFO/dump/boot_a.img` 与 `work/cn_*_dlkm/modules/`。

### 2. 刷入方式
- **TWRP / YARP / OrangeFox**：Install → 选择 `LaudaMod-GKI-dash-...-AK3.zip` → 滑动刷入 → 重启。
- **已 Root 手机（后续升级内核）**：直接在 SukiSU 管理器或 Horizon Kernel Flasher 等支持 AnyKernel3 的工具里刷入即可，无需进电脑或 Recovery。

### 3. 首次真机验证的兜底与排障（必读）
1. 刷前确认手里保留了国行原厂 `boot` 备份（本仓库在 `work/device_QOOFO/dump/boot_a.img`）。
2. 若刷入第一版纯 GKI 后**正常开机**：
   - 检查 `adb shell uname -r` 是否为新内核；
   - 检查 SukiSU 管理器是否显示 **Working (GKI)**；
   - 按 `SOP.md` 关口 7 验证 WiFi / 蓝牙 / 蜂窝 / 音频 / 相机 / 指纹 / GPS。
3. 若第一版出现**重启 / 死循环**（验证纯 GKI 是否缺国行 OGKI 配置的关键步骤）：
   - 进 fastboot 刷回国行原厂 `boot_a`：
     ```bash
     fastboot flash boot_a work/device_QOOFO/dump/boot_a.img
     fastboot reboot
     ```
   - 进系统或 TWRP 拉取 `/sys/fs/pstore/`（`console-ramoops*` / `dmesg-ramoops*`），即可精准定位 panic 原因。
