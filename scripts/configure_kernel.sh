#!/usr/bin/env bash
# Configure AOSP common-android15-6.6 GKI kernel tree for dash (LaudaMod Hybrid + SukiSU-Nova).
#
# What this script does inside an initialized AOSP kernel repo workspace:
#   1. Clones SukiSU-Nova directly from GitHub (avoiding third-party mirror URLs in setup.sh),
#      computes KSU_VERSION / KSU_VERSION_FULL up front, copies kernel/ into common/drivers/kernelsu/
#      (regular directory — no symlinks that break Kleaf Bazel sandboxes), and pins the version
#      in Kbuild so Kleaf's hermetic build never blocks on network curl or missing .git.
#   2. Updates common/arch/arm64/configs/gki_defconfig cleanly:
#      - Enables CONFIG_KSU=y (built-in GKI mode so LaudaMod init_boot upgrades never wipe root)
#      - Optional CONFIG_KPM=y (when ENABLE_KPM=true)
#      - Disables CONFIG_MODULE_SIG_PROTECT and CONFIG_MODULE_SIG_FORCE so the 78 Xiaomi-signed
#        CN system_dlkm .ko modules baked inside LaudaMod super.img load without EPERM
#      - Keeps CONFIG_MODVERSIONS=y and CONFIG_CFI_CLANG=y intact for android15-6.6 KMI compatibility
#   3. Neutralizes '-dirty' suffix in setlocalversion so vermagic/uname stays clean.
#   4. Adjusts Kleaf common/BUILD.bazel gates (check_defconfig / protected_exports_list).
#
# Usage:
#   configure_kernel.sh <aosp_kernel_workspace>
#
# Optional environment variables:
#   SUKISU_REPO     Git repo URL (default: https://github.com/SukiSU-Nova/SukiSU-Nova.git)
#   SUKISU_BRANCH   Branch / tag / commit to check out (default: main)
#   ENABLE_KPM      true | false (default: false)
set -euo pipefail

WS="${1:-}"
[ -n "$WS" ] && [ -d "$WS/common" ] || {
  echo "Usage: $0 <aosp_kernel_workspace>  (must contain common/)" >&2
  exit 1
}

SUKISU_REPO="${SUKISU_REPO:-https://github.com/SukiSU-Nova/SukiSU-Nova.git}"
SUKISU_BRANCH="${SUKISU_BRANCH:-main}"
ENABLE_KPM="${ENABLE_KPM:-false}"
COMMON="$WS/common"
DEFCONFIG="$COMMON/arch/arm64/configs/gki_defconfig"

[ -f "$DEFCONFIG" ] || { echo "Error: $DEFCONFIG not found" >&2; exit 1; }

# Helpers for idempotent defconfig edits (avoid duplicate lines, portable across GNU/BSD)
set_cfg() {
  local key="$1" val="$2"
  python3 - "$DEFCONFIG" "$key" "$val" <<'PY'
import re, sys
p, k, v = sys.argv[1], sys.argv[2], sys.argv[3]
lines = [l for l in open(p, "r", encoding="utf-8").read().splitlines()
         if not re.match(rf"^({re.escape(k)}=.*|# {re.escape(k)} is not set)$", l)]
lines.append(f"{k}={v}")
open(p, "w", encoding="utf-8").write("\n".join(lines) + "\n")
PY
}

unset_cfg() {
  local key="$1"
  python3 - "$DEFCONFIG" "$key" <<'PY'
import re, sys
p, k = sys.argv[1], sys.argv[2]
lines = [l for l in open(p, "r", encoding="utf-8").read().splitlines()
         if not re.match(rf"^({re.escape(k)}=.*|# {re.escape(k)} is not set)$", l)]
lines.append(f"# {k} is not set")
open(p, "w", encoding="utf-8").write("\n".join(lines) + "\n")
PY
}

echo "== 1/4 Integrating SukiSU-Nova ($SUKISU_REPO @ $SUKISU_BRANCH) =="
KSU_CLONE="$WS/.sukisu_src"
rm -rf "$KSU_CLONE" "$COMMON/drivers/kernelsu"
git clone --branch "$SUKISU_BRANCH" "$SUKISU_REPO" "$KSU_CLONE"

# Compute KSU_VERSION & KSU_VERSION_FULL outside Bazel's hermetic sandbox
KSU_COMMIT_COUNT="$(git -C "$KSU_CLONE" rev-list --count HEAD)"
KSU_SHORT_SHA="$(git -C "$KSU_CLONE" rev-parse --short=8 HEAD)"
KSU_LATEST_TAG="$(git -C "$KSU_CLONE" describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null | sed 's/^v//' || echo '3.0.0')"
KSU_VERSION="$(( 30000 + KSU_COMMIT_COUNT + 996 ))"
KSU_VERSION_FULL="v${KSU_LATEST_TAG}-${KSU_SHORT_SHA}@${SUKISU_BRANCH}"
echo "  Computed SukiSU version: $KSU_VERSION [$KSU_VERSION_FULL]"

# Dereference symlinks (-L): kernel/include/uapi is a symlink to top-level ../../uapi
cp -RL "$KSU_CLONE/kernel" "$COMMON/drivers/kernelsu"
test -s "$COMMON/drivers/kernelsu/include/uapi/app_profile.h" || {
  echo "Error: drivers/kernelsu/include/uapi/app_profile.h missing after copy" >&2
  exit 1
}

# Pin computed version in Kbuild so hermetic Kleaf build does not invoke network curl or git
python3 - "$COMMON/drivers/kernelsu/Kbuild" "$KSU_VERSION" "$KSU_VERSION_FULL" <<'PY'
import re, sys
p, ver, full = sys.argv[1], sys.argv[2], sys.argv[3]
txt = open(p, "r", encoding="utf-8").read()
# Neutralize network curl and git unshallow calls inside Kbuild
txt = re.sub(r'^\$\(shell cd \$\(KSU_SRC\).*fetch --unshallow.*\)$', '# (unshallow disabled for hermetic Kleaf)', txt, flags=re.M)
txt = re.sub(r'^KSU_RELEASE_VER\s*:=.*$', 'KSU_RELEASE_VER :=', txt, flags=re.M)
txt = re.sub(r'^RELEASE_COMMITS\s*:=.*$', 'RELEASE_COMMITS :=', txt, flags=re.M)
txt = re.sub(r'^KSU_VERSION\s*:=.*$', f'KSU_VERSION := {ver}', txt, flags=re.M)
txt = re.sub(r'^KSU_VERSION_FULL\s*:=.*$', f'KSU_VERSION_FULL := {full}', txt, flags=re.M)
open(p, "w", encoding="utf-8").write(txt)
PY

# Wire drivers/kernelsu into drivers/Makefile and drivers/Kconfig
DRIVER_MAKEFILE="$COMMON/drivers/Makefile"
DRIVER_KCONFIG="$COMMON/drivers/Kconfig"
grep -q 'kernelsu/' "$DRIVER_MAKEFILE" || printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> "$DRIVER_MAKEFILE"
if ! grep -q 'drivers/kernelsu/Kconfig' "$DRIVER_KCONFIG"; then
  python3 - "$DRIVER_KCONFIG" <<'PY'
import sys
p = sys.argv[1]
txt = open(p, "r", encoding="utf-8").read()
idx = txt.rfind("endmenu")
assert idx != -1, "endmenu not found in drivers/Kconfig"
txt = txt[:idx] + 'source "drivers/kernelsu/Kconfig"\n' + txt[idx:]
open(p, "w", encoding="utf-8").write(txt)
PY
fi

echo "== 2/4 Updating gki_defconfig for dash LaudaMod compatibility =="
# Built-in KernelSU (GKI mode) — survives LaudaMod init_boot upgrades
set_cfg CONFIG_KSU y

if [ "$ENABLE_KPM" = "true" ]; then
  echo "  Enabling CONFIG_KPM=y"
  set_cfg CONFIG_KPM y
fi

# CRITICAL for LaudaMod Hybrid:
# super.img contains 78 Xiaomi CN-signed system_dlkm .ko modules.
# A self-compiled GKI kernel with CONFIG_MODULE_SIG_PROTECT=y uses an ephemeral build key
# and would reject those 78 modules with EPERM. Disabling SIG_PROTECT allows them to load
# while keeping CONFIG_MODVERSIONS=y KMI CRC verification intact.
unset_cfg CONFIG_MODULE_SIG_PROTECT
unset_cfg CONFIG_MODULE_SIG_FORCE

# Keep core KMI safety flags explicit
set_cfg CONFIG_MODVERSIONS y
set_cfg CONFIG_CFI_CLANG y
set_cfg CONFIG_IKCONFIG y
set_cfg CONFIG_IKCONFIG_PROC y

# Useful extras that do NOT alter KMI structs
set_cfg CONFIG_TMPFS_XATTR y
set_cfg CONFIG_TMPFS_POSIX_ACL y

echo "== 3/4 Neutralizing -dirty suffix in setlocalversion =="
if [ -f "$COMMON/scripts/setlocalversion" ]; then
  python3 - "$COMMON/scripts/setlocalversion" <<'PY'
import sys
p = sys.argv[1]
txt = open(p, "r", encoding="utf-8").read()
txt = txt.replace(" -dirty", "").replace('printf "%s" -dirty', "true")
open(p, "w", encoding="utf-8").write(txt)
PY
fi

echo "== 4/4 Relaxing Kleaf release-only gates (check_defconfig & protected_exports) =="
# Empty (rather than delete) protected_exports files so Bazel targets referencing them still resolve
for f in "$COMMON"/android/abi_gki_protected_exports_*; do
  [ -f "$f" ] && : > "$f"
done

# Disable check_defconfig in build.config.gki* (Kleaf runs POST_DEFCONFIG_CMDS=check_defconfig)
for cfg in "$COMMON"/build.config.gki*; do
  [ -f "$cfg" ] || continue
  python3 - "$cfg" <<'PY'
import re, sys
p = sys.argv[1]
txt = open(p, "r", encoding="utf-8").read()
new = re.sub(r'\bcheck_defconfig\b', 'true', txt)
if new != txt:
    open(p, "w", encoding="utf-8").write(new)
    print(f"  Neutralized check_defconfig in {p}")
PY
done

# Also neutralize check_defconfig inside Kleaf .bzl / BUILD.bazel (do NOT strip function params!)
for bzl in "$COMMON/BUILD.bazel" "$WS/build/kernel/kleaf/common_kernels.bzl" "$WS/build/kernel/kleaf/impl/common_kernels.bzl"; do
  [ -f "$bzl" ] || continue
  python3 - "$bzl" <<'PY'
import re, sys
path = sys.argv[1]
txt = open(path, "r", encoding="utf-8").read()
orig = txt
txt = re.sub(r'check_defconfig\s*=\s*"[^"]+"', 'check_defconfig = "disabled"', txt)
if txt != orig:
    open(path, "w", encoding="utf-8").write(txt)
    print(f"  Patched {path} (check_defconfig=disabled)")
PY
done

if [ -f "$WS/build/kernel/build_utils.sh" ]; then
  python3 - "$WS/build/kernel/build_utils.sh" <<'PY'
import re, sys
p = sys.argv[1]
txt = open(p, "r", encoding="utf-8").read()
new = re.sub(r'(function\s+check_defconfig\s*\(\)\s*\{)', r'\1\n  return 0', txt)
if new != txt:
    open(p, "w", encoding="utf-8").write(new)
    print(f"  Neutralized check_defconfig() in {p}")
PY
fi

echo "Done configuring $COMMON."
