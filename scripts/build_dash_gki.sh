#!/usr/bin/env bash
# Direct-Make GKI 6.6.165 builder for Redmi Turbo 5 Max / POCO X8 Pro Max (dash / MT6991)
# LaudaMod Hybrid + SukiSU-Nova built-in.
#
# Architecture & Attribution:
#   - Kernel 6.6.164 -> 6.6.165 merge, KABI preservation patches (0013, 0015-0021),
#     dash 39-bit 4K PMD pagetable fixes (0014, 0022), and 3,725-symbol KMI CRC reference
#     derived from Hhz0823/t5max-kernel-drivers (GPL-2.0).
#   - Adapted for LaudaMod Hybrid:
#       * Built-in SukiSU-Nova (GKI mode, preinit runner.elf verified)
#       * CONFIG_MODULE_SIG_PROTECT disabled so CN 4.0.4 signed system_dlkm in super.img loads
#       * Clean uname -r: 6.6.165-android15-8-<tag>-4k (no -dirty)
#       * Outputs LZ4 Legacy Image.lz4 (02 21 4c 18) ready for pack_ak3.sh
#
# Usage:
#   WORK_DIR=/tmp/work OUT_DIR=/tmp/out bash scripts/build_dash_gki.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
WORK_DIR="${WORK_DIR:-$PWD/work}"
OUT_DIR="${OUT_DIR:-$PWD/dist}"

SUKISU_REPO="${SUKISU_REPO:-https://github.com/SukiSU-Nova/SukiSU-Nova.git}"
SUKISU_BRANCH="${SUKISU_BRANCH:-main}"
ENABLE_KPM="${ENABLE_KPM:-false}"
LOCALVERSION_TAG="${LOCALVERSION_TAG:-laudamod}"
JOBS="${JOBS:-$(nproc 2>/dev/null || echo 4)}"

CLANG_DIR="$WORK_DIR/clang-r510928"
KERNEL_DIR="$WORK_DIR/kernel-android15-6.6-lts"
KBUILD_OUT="$WORK_DIR/out-android15-6.6-lts"

# Pinned ACK android15-6.6-lts baseline (6.6.164, Clang r510928, KMI gen 8)
PINNED_ACK_COMMIT="807d8c34a74fa74debabf4e5a72b950baddd3c9b"
STABLE_PATCH_URL="https://cdn.kernel.org/pub/linux/kernel/v6.x/incr/patch-6.6.164-165.xz"
STABLE_PATCH_SHA="8de21a1ac312486e64154754b6c6fbf4d78f68076c6ee40bb48e49e77e8fa44d"

log() { printf '\n[laudamod-gki] %s\n' "$*"; }
die() { printf '\n[ERROR] %s\n' "$*" >&2; exit 1; }

mkdir -p "$WORK_DIR" "$OUT_DIR" "$KBUILD_OUT"

# 1. Exact AOSP Clang 18 (r510928) matching stock dash 6.6.118-android15-8
setup_toolchain() {
  if [ -x "$CLANG_DIR/bin/clang" ]; then
    log "Reusing cached AOSP Clang r510928 at $CLANG_DIR"
  else
    log "Downloading AOSP Clang 18 (r510928)..."
    mkdir -p "$CLANG_DIR"
    local url_primary="https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/heads/android15-release/clang-r510928.tar.gz"
    local url_backup="https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/tags/android-15.0.0_r1/clang-r510928.tar.gz"
    if ! curl -fsSL --retry 3 --retry-delay 5 "$url_primary" | tar -xz -C "$CLANG_DIR"; then
      log "Primary Clang URL failed, retrying backup tag..."
      curl -fsSL --retry 3 --retry-delay 5 "$url_backup" | tar -xz -C "$CLANG_DIR"
    fi
  fi
  export PATH="$CLANG_DIR/bin:$PATH"
  "$CLANG_DIR/bin/clang" --version | head -n 2
}

# 2. Shallow-clone ACK android15-6.6-lts and pin exact commit
fetch_kernel() {
  if [ ! -d "$KERNEL_DIR/.git" ]; then
    log "Cloning android15-6.6-lts kernel source..."
    git clone --depth=1 --branch android15-6.6-lts \
      https://android.googlesource.com/kernel/common.git "$KERNEL_DIR"
  fi
  if [ "$(git -C "$KERNEL_DIR" rev-parse HEAD)" != "$PINNED_ACK_COMMIT" ]; then
    git -C "$KERNEL_DIR" fetch --depth=1 origin "$PINNED_ACK_COMMIT"
    git -C "$KERNEL_DIR" checkout --detach "$PINNED_ACK_COMMIT"
  fi
  [ "$(git -C "$KERNEL_DIR" rev-parse HEAD)" = "$PINNED_ACK_COMMIT" ] || die "Unexpected ACK commit"
  grep -qx 'CLANG_VERSION=r510928' "$KERNEL_DIR/build.config.constants" || die "Unexpected Clang revision"
  grep -qx 'KMI_GENERATION=8' "$KERNEL_DIR/build.config.common" || die "Unexpected KMI generation"
}

# 3. Apply 6.6.165 stable delta, dash PMD pagetable fixes, KABI patches, and SukiSU-Nova
prepare_source() {
  cd "$KERNEL_DIR"
  git checkout -- . 2>/dev/null || true
  git clean -fdq drivers/kernelsu localversion-android 2>/dev/null || true

  log "Applying Linux 6.6.164 -> 6.6.165 incremental + Android merge + dash KABI/PMD patches..."
  local patchfile="$WORK_DIR/patch-6.6.164-165.xz"
  curl -fsSL --retry 3 "$STABLE_PATCH_URL" -o "$patchfile"
  printf '%s  %s\n' "$STABLE_PATCH_SHA" "$patchfile" | sha256sum -c -

  local exclusions=() path
  while read -r path; do
    [ -n "$path" ] && exclusions+=("--exclude=$path")
  done < "$ROOT_DIR/patches/0015-ack-6.6.165-merge.paths"

  xz -dc "$patchfile" | git apply "${exclusions[@]}" -
  git apply "$ROOT_DIR/patches/0015-ack-6.6.165-merge.patch"
  grep -qx 'SUBLEVEL = 165' Makefile || die "Failed to reach Linux 6.6.165"

  for p in \
    0016-kernfs-stock-kabi.patch \
    0017-net-ack-compat.patch \
    0018-io-stock-kabi.patch \
    0019-bpf-hci-stock-kabi.patch \
    0020-tcp-stock-kabi.patch \
    0021-certs-der-length.patch \
    0022-arm64-module-tables.patch \
    0006-icc-disable-writable-debugfs-test.patch \
    0013-dash-network-kabi.patch \
    0014-dash-vmap-pmd-check.patch \
    0003-mm-khugepaged-default-never-dash.patch \
    0025-droidspaces-sysvipc-kabi.patch
  do
    log "  applying $p"
    git apply "$ROOT_DIR/patches/$p"
  done

  # Clean deterministic release string: 6.6.165-android15-8-laudamod-4k
  local clean_tag
  clean_tag="$(printf '%s' "$LOCALVERSION_TAG" | tr -cd 'a-zA-Z0-9._-')"
  if [ -n "$clean_tag" ]; then
    printf '%s\n' "-android15-8-${clean_tag}" > "$KERNEL_DIR/localversion-android"
  else
    printf '%s\n' "-android15-8" > "$KERNEL_DIR/localversion-android"
  fi
  rm -f "$KERNEL_DIR/localversion-gki"

  # Integrate SukiSU-Nova directly from GitHub with dereferenced uapi symlink & pinned version
  log "Integrating SukiSU-Nova ($SUKISU_REPO @ $SUKISU_BRANCH)..."
  local ksu_clone="$WORK_DIR/sukisu_src"
  rm -rf "$ksu_clone" "$KERNEL_DIR/drivers/kernelsu"
  git clone --branch "$SUKISU_BRANCH" "$SUKISU_REPO" "$ksu_clone"

  local ksu_count ksu_sha ksu_tag ksu_ver ksu_full
  ksu_count="$(git -C "$ksu_clone" rev-list --count HEAD)"
  ksu_sha="$(git -C "$ksu_clone" rev-parse --short=8 HEAD)"
  ksu_tag="$(git -C "$ksu_clone" describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null | sed 's/^v//' || echo '3.0.0')"
  ksu_ver="$(( 30000 + ksu_count + 996 ))"
  ksu_full="v${ksu_tag}-${ksu_sha}@${SUKISU_BRANCH}"
  log "  SukiSU-Nova version: $ksu_ver [$ksu_full]"
  printf '%s\n' "$ksu_ver" > "$OUT_DIR/ksu.version"
  printf '%s\n' "$ksu_full" > "$OUT_DIR/ksu.version_full"

  cp -RL "$ksu_clone/kernel" "$KERNEL_DIR/drivers/kernelsu"
  test -s "$KERNEL_DIR/drivers/kernelsu/include/uapi/app_profile.h" || die "SukiSU uapi/app_profile.h missing"

  python3 - "$KERNEL_DIR/drivers/kernelsu/Kbuild" "$ksu_ver" "$ksu_full" <<'PY'
import re, sys
p, ver, full = sys.argv[1], sys.argv[2], sys.argv[3]
txt = open(p, "r", encoding="utf-8").read()
txt = re.sub(r'^\$\(shell cd \$\(KSU_SRC\).*fetch --unshallow.*\)$', '# disabled', txt, flags=re.M)
txt = re.sub(r'^KSU_RELEASE_VER\s*:=.*$', 'KSU_RELEASE_VER :=', txt, flags=re.M)
txt = re.sub(r'^RELEASE_COMMITS\s*:=.*$', 'RELEASE_COMMITS :=', txt, flags=re.M)
txt = re.sub(r'^KSU_VERSION\s*:=.*$', f'KSU_VERSION := {ver}', txt, flags=re.M)
txt = re.sub(r'^KSU_VERSION_FULL\s*:=.*$', f'KSU_VERSION_FULL := {full}', txt, flags=re.M)
open(p, "w", encoding="utf-8").write(txt)
PY

  grep -q 'kernelsu/' "$KERNEL_DIR/drivers/Makefile" || printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> "$KERNEL_DIR/drivers/Makefile"
  if ! grep -q 'drivers/kernelsu/Kconfig' "$KERNEL_DIR/drivers/Kconfig"; then
    python3 - "$KERNEL_DIR/drivers/Kconfig" <<'PY'
import sys
p = sys.argv[1]
txt = open(p, "r", encoding="utf-8").read()
idx = txt.rfind("endmenu")
assert idx != -1
txt = txt[:idx] + 'source "drivers/kernelsu/Kconfig"\n' + txt[idx:]
open(p, "w", encoding="utf-8").write(txt)
PY
  fi
}

# 4. Configure, build, verify 3,725+ stock KMI CRCs, and compress LZ4 Legacy
build_and_verify() {
  cd "$KERNEL_DIR"
  local make_args=(
    "O=$KBUILD_OUT"
    "ARCH=arm64"
    "LLVM=1"
    "LLVM_IAS=1"
    "CC=clang"
    "LD=ld.lld"
    "AR=llvm-ar"
    "NM=llvm-nm"
    "OBJCOPY=llvm-objcopy"
    "OBJDUMP=llvm-objdump"
    "STRIP=llvm-strip"
    "CROSS_COMPILE=aarch64-linux-gnu-"
    "LOCALVERSION="
    "KCFLAGS=-D__ANDROID_COMMON_KERNEL__"
  )

  log "Generating gki_defconfig + laudamod_dash_6.6.fragment..."
  make "${make_args[@]}" gki_defconfig
  ARCH=arm64 KCONFIG_CONFIG="$KBUILD_OUT/.config" \
    "$KERNEL_DIR/scripts/kconfig/merge_config.sh" -m -r \
    "$KBUILD_OUT/.config" "$ROOT_DIR/configs/laudamod_dash_6.6.fragment"

  "$KERNEL_DIR/scripts/config" --file "$KBUILD_OUT/.config" \
    -e CONFIG_KSU \
    -e CONFIG_KPROBES \
    -e CONFIG_KPROBE_EVENTS \
    -d CONFIG_KSU_DEBUG \
    -d CONFIG_KSU_DISABLE_MANAGER \
    -d CONFIG_KSU_DISABLE_POLICY \
    -d CONFIG_MODULE_SIG_PROTECT \
    -d CONFIG_MODULE_SIG_FORCE

  if [ "$ENABLE_KPM" = "true" ]; then
    "$KERNEL_DIR/scripts/config" --file "$KBUILD_OUT/.config" -e CONFIG_KPM
  else
    "$KERNEL_DIR/scripts/config" --file "$KBUILD_OUT/.config" -d CONFIG_KPM
  fi

  make "${make_args[@]}" olddefconfig

  # Assert critical KMI, LaudaMod Hybrid & Droidspaces-OSS flags before compiling
  for opt in CONFIG_CFI_CLANG CONFIG_MODVERSIONS CONFIG_LTO_NONE CONFIG_ARM64_4K_PAGES \
             CONFIG_MODULE_SIG CONFIG_KSU CONFIG_KPROBES CONFIG_EXT4_FS CONFIG_IKCONFIG \
             CONFIG_SYSVIPC CONFIG_POSIX_MQUEUE CONFIG_IPC_NS CONFIG_PID_NS CONFIG_DEVTMPFS; do
    grep -qx "${opt}=y" "$KBUILD_OUT/.config" || die "Required config ${opt}=y lost!"
  done
  for off in CONFIG_MODULE_SIG_PROTECT CONFIG_MODULE_SIG_FORCE CONFIG_DEVTMPFS_MOUNT \
             CONFIG_CFS_BANDWIDTH CONFIG_CGROUP_PIDS CONFIG_BRIDGE_NETFILTER; do
    ! grep -qx "${off}=y" "$KBUILD_OUT/.config" || die "Forbidden config ${off}=y enabled!"
  done

  # Build UAPI headers first so SukiSU-Nova embeds preinit/runner.elf, then fail fast on SukiSU
  log "Building UAPI headers + SELinux + SukiSU-Nova (fail-fast)..."
  make -j"$JOBS" "${make_args[@]}" headers
  test -s "$KBUILD_OUT/usr/include/linux/unistd.h" || die "UAPI headers missing"
  mkdir -p "$KBUILD_OUT/drivers/kernelsu/preinit"
  make -j"$JOBS" "${make_args[@]}" security/selinux/
  make -j"$JOBS" "${make_args[@]}" drivers/kernelsu/
  test -s "$KBUILD_OUT/drivers/kernelsu/preinit/runner.elf" || die "SukiSU preinit/runner.elf not built"

  log "Building full Linux 6.6.165 GKI Image + modules ($JOBS jobs)..."
  make -j"$JOBS" "${make_args[@]}" Image modules

  local krel
  krel="$(cat "$KBUILD_OUT/include/config/kernel.release")"
  log "Built kernel release: $krel"
  grep -Eq ' [Tt] kernelsu_init$' "$KBUILD_OUT/System.map" || die "kernelsu_init symbol missing in System.map"

  # Full 3,725-symbol stock KMI + 1,390 GKI export CRC verification
  log "Verifying Module.symvers against dash 3,725 stock KMI CRCs..."
  python3 "$SCRIPT_DIR/verify_kmi.py" \
    --symvers "$KBUILD_OUT/Module.symvers" \
    --configs-dir "$ROOT_DIR/configs" \
    --report "$OUT_DIR/kmi_report.txt"

  cp "$KBUILD_OUT/arch/arm64/boot/Image" "$OUT_DIR/Image"
  cp "$KBUILD_OUT/Module.symvers" "$OUT_DIR/Module.symvers"
  cp "$KBUILD_OUT/.config" "$OUT_DIR/kernel.config"
  cp "$KBUILD_OUT/include/config/kernel.release" "$OUT_DIR/kernel.release"

  # Compress Image -> LZ4 Legacy (02 21 4c 18) required by MTK LK
  lz4 -l -12 --favor-decSpeed -f "$OUT_DIR/Image" "$OUT_DIR/Image.lz4"
  log "Output ready: $OUT_DIR/Image.lz4 ($(wc -c < "$OUT_DIR/Image.lz4" | tr -d ' ') bytes)"
}

setup_toolchain
fetch_kernel
prepare_source
build_and_verify
