#!/usr/bin/env python3
"""Verify built Module.symvers against dash stock KMI CRC reference tables.

Checks every symbol in:
  - configs/dash-stock-kmi.tsv   (3,725 stock module-referenced kernel symbols)
  - configs/dash-gki-exports.tsv (1,390 GKI module export symbols)
Fails non-zero on ANY missing symbol or CRC mismatch so KMI regressions never ship.
"""
import argparse
import os
import sys
from pathlib import Path


def load_tsv(path):
    out = {}
    for line in Path(path).read_text(encoding="utf-8").splitlines():
        parts = line.strip().split()
        if len(parts) >= 2 and parts[1].startswith("0x"):
            out[parts[0]] = parts[1].lower()
    return out


def load_symvers(path):
    vmlinux = {}
    all_syms = {}
    for line in Path(path).read_text(encoding="utf-8").splitlines():
        parts = line.strip().split()
        if len(parts) < 3:
            continue
        crc, name, owner = parts[0].lower(), parts[1], parts[2]
        all_syms[name] = crc
        if owner == "vmlinux":
            vmlinux[name] = crc
    return vmlinux, all_syms


def check_table(label, ref, built):
    missing = []
    mismatched = []
    for sym, expected_crc in sorted(ref.items()):
        got = built.get(sym)
        if got is None:
            missing.append((sym, expected_crc))
        elif got != expected_crc:
            mismatched.append((sym, expected_crc, got))
    return missing, mismatched


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--symvers", required=True, help="Path to built Module.symvers")
    ap.add_argument("--configs-dir", required=True, help="Path to configs/ containing *.tsv")
    ap.add_argument("--report", help="Optional output path for KMI report")
    args = ap.parse_args()

    vmlinux, all_syms = load_symvers(args.symvers)
    cfg_dir = Path(args.configs_dir)
    stock_ref = load_tsv(cfg_dir / "dash-stock-kmi.tsv")
    gki_ref = load_tsv(cfg_dir / "dash-gki-exports.tsv")

    lines = [
        f"== dash KMI CRC Verification ==",
        f"  Module.symvers exports: {len(vmlinux)} vmlinux, {len(all_syms)} total",
    ]
    failed = False

    for label, ref, pool in [
        ("dash-stock-kmi.tsv (vendor+system stock refs)", stock_ref, all_syms),
        ("dash-gki-exports.tsv (vmlinux GKI exports)", gki_ref, vmlinux),
    ]:
        missing, mismatched = check_table(label, ref, pool)
        matched = len(ref) - len(missing) - len(mismatched)
        lines.append(f"  {label}: {matched}/{len(ref)} exact match (missing={len(missing)}, crc_mismatch={len(mismatched)})")
        if missing:
            failed = True
            for sym, exp in missing[:25]:
                lines.append(f"    MISSING: {sym} (expected {exp})")
        if mismatched:
            failed = True
            for sym, exp, got in mismatched[:25]:
                lines.append(f"    CRC DIFF: {sym} expected={exp} got={got}")

    # Verify key sentinel symbols explicitly (some like hci_register_dev live in bluetooth.ko -> all_syms)
    sentinels = {
        "module_layout": "0x4e276f37",
        "bpf_prog_put": "0x8c096744",
        "hci_register_dev": "0x514b6b5e",
        "__alloc_skb": "0xb9f2c53a",
    }
    for sym, exp in sentinels.items():
        got = all_syms.get(sym, "<missing>")
        ok = got == exp
        lines.append(f"  sentinel {sym}: {got} ({'OK' if ok else 'FAIL expected ' + exp})")
        if not ok:
            failed = True

    text = "\n".join(lines) + "\n"
    print(text, end="")
    if args.report:
        os.makedirs(os.path.dirname(os.path.abspath(args.report)), exist_ok=True)
        Path(args.report).write_text(text, encoding="utf-8")

    if failed:
        raise SystemExit("FAIL: dash KMI CRC verification failed!")
    print("PASS: all dash stock KMI symbol CRCs match 100%.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
