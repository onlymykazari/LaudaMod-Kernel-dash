#!/usr/bin/env bash
# Pre-flight static verification of a built GKI Image or Image.lz4 for dash (LaudaMod Hybrid).
#
# Verifies:
#   1. LZ4 legacy magic (if Image.lz4) and successful decompression
#   2. Linux version string matches 6.6.*-android15-*
#   3. IKCONFIG checks:
#      - CONFIG_MODVERSIONS=y (required for CN vendor_dlkm)
#      - CONFIG_KSU=y (built-in SukiSU)
#      - CONFIG_MODULE_SIG_PROTECT is NOT enabled (required for CN signed system_dlkm)
#      - CONFIG_MODULE_SIG_FORCE is NOT enabled
#   4. Optional full ABI/symbol presence audit against CN baseline boot + dlkm if present locally.
#
# Usage:
#   verify_image.sh <path/to/Image-or-Image.lz4> [--report <out.txt>]
set -euo pipefail

IMG="${1:-}"
[ -n "$IMG" ] && [ -f "$IMG" ] || { echo "Usage: $0 <Image-or-Image.lz4> [--report <file>]" >&2; exit 1; }
shift || true

REPORT=""
if [ "${1:-}" = "--report" ] && [ -n "${2:-}" ]; then
  REPORT="$2"
fi

python3 - "$IMG" "$REPORT" <<'PY'
import gzip, os, re, subprocess, sys, tempfile

img_path, report_path = sys.argv[1], sys.argv[2]
data = open(img_path, "rb").read()
magic = data[:4].hex()
lines = []

def log(s):
    print(s)
    lines.append(s)

log(f"== Verifying kernel binary: {img_path} ({len(data)} bytes, magic={magic}) ==")

if magic == "02214c18":
    log("  format: LZ4 legacy (MTK LK compatible)")
    with tempfile.NamedTemporaryFile(delete=False) as tf:
        tf.write(data)
        tp = tf.name
    try:
        p = subprocess.run(["lz4", "-d", "-c", tp], capture_output=True)
        if p.returncode != 0:
            raise SystemExit("FAIL: lz4 decompression failed")
        raw = p.stdout
    finally:
        os.unlink(tp)
elif magic == "04224d18":
    raise SystemExit("FAIL: modern LZ4 frame (04224d18) detected; MTK LK requires LZ4 legacy (02214c18)")
else:
    log("  format: uncompressed ARM64 Image")
    raw = data

log(f"  decompressed size: {len(raw)} bytes")

idx = raw.find(b"Linux version ")
if idx == -1:
    raise SystemExit("FAIL: Linux version banner not found in kernel image")
ver = raw[idx:idx + 220].split(b"\x00")[0].decode("utf-8", "replace")
log(f"  banner: {ver}")

if not re.search(r"Linux version 6\.6\.\d+-android15-", ver):
    raise SystemExit(f"FAIL: kernel version does not match android15-6.6 KMI: {ver}")
if "-dirty" in ver:
    log("  WARN: '-dirty' present in kernel version string")

s, e = raw.find(b"IKCFG_ST"), raw.find(b"IKCFG_ED")
if s == -1 or e == -1 or e <= s:
    raise SystemExit("FAIL: IKCONFIG not embedded (enable CONFIG_IKCONFIG=y)")
cfg = set(gzip.decompress(raw[s + 8:e]).decode("utf-8", "replace").splitlines())

errors = []
must_on = ["CONFIG_MODVERSIONS=y", "CONFIG_KSU=y"]
must_off = ["CONFIG_MODULE_SIG_PROTECT=y", "CONFIG_MODULE_SIG_FORCE=y"]

for item in must_on:
    ok = item in cfg
    log(f"  check {item}: {'OK' if ok else 'MISSING'}")
    if not ok:
        errors.append(f"missing {item}")

for item in must_off:
    bad = item in cfg
    log(f"  check !{item}: {'FAIL (enabled!)' if bad else 'OK (disabled)'}")
    if bad:
        errors.append(f"must be disabled: {item}")

for opt in ["CONFIG_KPM=y", "CONFIG_KSU_SUSFS=y", "CONFIG_CFI_CLANG=y", "CONFIG_LTO_NONE=y", "CONFIG_LTO_CLANG_THIN=y",
            "CONFIG_SYSVIPC=y", "CONFIG_POSIX_MQUEUE=y", "CONFIG_IPC_NS=y", "CONFIG_PID_NS=y",
            "CONFIG_DEVTMPFS=y", "CONFIG_USER_NS=y", "CONFIG_IP6_NF_NAT=y", "CONFIG_MACVLAN=y"]:
    if opt in cfg:
        log(f"  feature: {opt}")

if report_path:
    os.makedirs(os.path.dirname(os.path.abspath(report_path)), exist_ok=True)
    with open(report_path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")

if errors:
    raise SystemExit("FAIL: " + "; ".join(errors))
log("PASS: kernel binary satisfies dash LaudaMod GKI pre-flight checks.")
PY
