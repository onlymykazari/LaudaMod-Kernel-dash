#!/usr/bin/env bash
# Package a compiled GKI kernel (Image or Image.lz4) into a dash AnyKernel3 flashable zip.
#
# Guarantees:
#   - Compresses raw ARM64 Image into LZ4 LEGACY format (magic 02 21 4c 18, required by MTK LK)
#     or verifies an existing Image.lz4 already carries LZ4 legacy magic.
#   - Overlays kernel_ak3/anykernel_overlay/ onto osm0sis/AnyKernel3 (auto-cloned or --ak3-dir).
#   - Produces a clean zip without .git / README / macOS metadata, plus a .sha256 file.
#
# Usage:
#   pack_ak3.sh --image <path/to/Image-or-Image.lz4> --out <output.zip> [--ak3-dir <dir>] [--version <str>]
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
OVERLAY="$HERE/../anykernel_overlay"

IMAGE=""
OUT=""
AK3_DIR=""
VERSION_LABEL=""

while [ $# -gt 0 ]; do
  case "$1" in
    --image) IMAGE="$2"; shift 2 ;;
    --out) OUT="$2"; shift 2 ;;
    --ak3-dir) AK3_DIR="$2"; shift 2 ;;
    --version) VERSION_LABEL="$2"; shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

[ -n "$IMAGE" ] && [ -f "$IMAGE" ] || { echo "Error: --image file required" >&2; exit 1; }
[ -n "$OUT" ] || { echo "Error: --out path required" >&2; exit 1; }
[ -f "$OVERLAY/anykernel.sh" ] || { echo "Error: missing $OVERLAY/anykernel.sh" >&2; exit 1; }

for tool in lz4 zip od; do
  command -v "$tool" >/dev/null 2>&1 || { echo "Error: required tool missing: $tool" >&2; exit 1; }
done

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

STAGE="$WORK/ak3"
if [ -n "$AK3_DIR" ]; then
  [ -d "$AK3_DIR" ] || { echo "Error: --ak3-dir does not exist: $AK3_DIR" >&2; exit 1; }
  cp -R "$AK3_DIR" "$STAGE"
else
  command -v git >/dev/null 2>&1 || { echo "Error: git required to clone osm0sis/AnyKernel3" >&2; exit 1; }
  echo "== Cloning osm0sis/AnyKernel3 (master + arm64-tools overlay) =="
  git clone --depth=1 --branch master https://github.com/osm0sis/AnyKernel3.git "$STAGE"
  # dash (MT6991) is a 64-bit-only SoC (no AArch32 EL0); replace 32-bit tools/* with arm64-tools!
  ARM64_TOOLS="$WORK/ak3_arm64_tools"
  git clone --depth=1 --branch arm64-tools https://github.com/osm0sis/AnyKernel3.git "$ARM64_TOOLS"
  rm -rf "$ARM64_TOOLS/.git"
  cp -f "$ARM64_TOOLS/"* "$STAGE/tools/"
  chmod 755 "$STAGE/tools/"*
fi

# Verify zip structure & 64-bit ARM64 tool binaries
[ -f "$STAGE/META-INF/com/google/android/update-binary" ] || { echo "Error: missing update-binary" >&2; exit 1; }
[ -f "$STAGE/tools/ak3-core.sh" ] || { echo "Error: missing tools/ak3-core.sh" >&2; exit 1; }
if [ -f "$STAGE/tools/magiskboot" ] && command -v file >/dev/null 2>&1; then
  for bin in magiskboot busybox; do
    [ -f "$STAGE/tools/$bin" ] || continue
    binfo="$(file -b "$STAGE/tools/$bin")"
    echo "== tools/$bin: $binfo =="
    case "$binfo" in
      *"64-bit"*aarch64*|*"64-bit"*ARM*) ;;
      *)
        echo "Error: tools/$bin is NOT 64-bit ARM64 (dash/MT6991 cannot execute 32-bit ARM binaries)!" >&2
        exit 1
        ;;
    esac
  done
fi

# Clean template leftovers that should not be shipped
rm -rf "$STAGE/.git" "$STAGE/.github" "$STAGE/README.md" "$STAGE/LICENSE" \
       "$STAGE/Image"* "$STAGE/zImage"* "$STAGE/dtb"* "$STAGE/dtbo"* "$STAGE/modules" "$STAGE/patch" "$STAGE/ramdisk"

# Apply dash-specific AnyKernel3 overlay
cp "$OVERLAY/anykernel.sh" "$STAGE/anykernel.sh"
[ -f "$OVERLAY/banner" ] && cp "$OVERLAY/banner" "$STAGE/banner"
chmod 755 "$STAGE/anykernel.sh"

# Stamp version into kernel.string if provided
if [ -n "$VERSION_LABEL" ]; then
  python3 - "$STAGE/anykernel.sh" "$VERSION_LABEL" <<'PY'
import sys
p, ver = sys.argv[1], sys.argv[2]
txt = open(p, "r", encoding="utf-8").read()
txt = txt.replace(
    "kernel.string=LaudaMod GKI Kernel (SukiSU-Ultra) for dash",
    f"kernel.string=LaudaMod GKI Kernel ({ver}) for dash",
    1,
)
open(p, "w", encoding="utf-8").write(txt)
PY
fi

# Inspect input kernel magic:
#   02214c18 = LZ4 legacy (exact format used by CN/EEA dash boot.img and required by MTK LK)
#   04224d18 = modern LZ4 frame (NOT bootable on MTK LK; must decompress and recompress with -l)
magic="$(od -An -tx1 -N4 "$IMAGE" | tr -d ' \t\r\n')"
case "$magic" in
  02214c18)
    echo "== Input is already LZ4 legacy (02214c18); copying as Image.lz4 =="
    cp "$IMAGE" "$STAGE/Image.lz4"
    ;;
  04224d18)
    echo "== Input is modern LZ4 frame (04224d18); converting to LZ4 legacy (02214c18) =="
    lz4 -d -c "$IMAGE" | lz4 -l -12 --favor-decSpeed -c > "$STAGE/Image.lz4"
    ;;
  *)
    echo "== Compressing raw kernel Image to LZ4 legacy (02214c18) =="
    lz4 -l -12 --favor-decSpeed -c "$IMAGE" > "$STAGE/Image.lz4"
    ;;
esac

out_magic="$(od -An -tx1 -N4 "$STAGE/Image.lz4" | tr -d ' \t\r\n')"
[ "$out_magic" = "02214c18" ] || {
  echo "Error: packaged Image.lz4 has unexpected magic $out_magic (expected 02214c18)" >&2
  exit 1
}

mkdir -p "$(dirname "$OUT")"
OUT_ABS="$(cd "$(dirname "$OUT")" && pwd)/$(basename "$OUT")"
rm -f "$OUT_ABS"

echo "== Creating AnyKernel3 zip: $OUT_ABS =="
(cd "$STAGE" && COPYFILE_DISABLE=1 zip -q -r9 "$OUT_ABS" . -x '*.DS_Store')

if command -v sha256sum >/dev/null 2>&1; then
  (cd "$(dirname "$OUT_ABS")" && sha256sum "$(basename "$OUT_ABS")" > "$(basename "$OUT_ABS").sha256")
else
  (cd "$(dirname "$OUT_ABS")" && shasum -a 256 "$(basename "$OUT_ABS")" > "$(basename "$OUT_ABS").sha256")
fi

echo "Packaged: $OUT_ABS ($(wc -c < "$OUT_ABS" | tr -d ' ') bytes)"
cat "${OUT_ABS}.sha256"
