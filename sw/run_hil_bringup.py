#!/usr/bin/env python3
"""
Taalas Commercial SoC Hardware-in-the-Loop (HIL) Bring-Up Runner (sw/run_hil_bringup.py)
Demonstrates the complete commercial host-driver silicon bring-up sequence:
  1. Single-source CSR map validation (`sw/taalas_csr_map.json` == `sw/taalas_regs.h` == RTL)
  2. Binary DMA weight image packaging with IEEE 802.3 CRC-32 header
  3. Host driver HAL lifecycle (probe -> init -> MBIST -> DMA -> submit -> telemetry)
  4. Optional live execution against compiled VCS `simv_soc` (`--simv`)
"""
from __future__ import annotations

import argparse
import json
import re
import subprocess
from pathlib import Path
from typing import Dict

from taalas_driver import ScriptedHILTransport, TaalasHostDriver, pack_dma_binary


def verify_csr_consistency(repo_root: Path) -> Dict[str, object]:
    spec = json.loads((repo_root / "sw" / "taalas_csr_map.json").read_text(encoding="utf-8"))
    rtl = (repo_root / "rtl_v3" / "taalas_stories260k_soc_top.sv").read_text(encoding="utf-8")
    hdr = (repo_root / "sw" / "taalas_regs.h").read_text(encoding="utf-8")

    rtl_map = {
        m.group(1): int(m.group(2), 16)
        for m in re.finditer(r"localparam\s+logic\s+\[7:0\]\s+CSR_(\w+)\s*=\s*8'h([0-9A-Fa-f]+)", rtl)
    }
    hdr_map = {
        m.group(1): int(m.group(2), 16)
        for m in re.finditer(r"#define\s+TAALAS_REG_(\w+)\s+\(0x([0-9A-Fa-f]+)U\)", hdr)
    }
    mismatches = []
    for reg in spec["registers"]:
        name = reg["name"]
        off = int(reg["offset"], 16)
        if rtl_map.get(name) != off:
            mismatches.append(f"RTL mismatch for {name}: spec=0x{off:02x} rtl={rtl_map.get(name)}")
        if hdr_map.get(name) != off:
            mismatches.append(f"Header mismatch for {name}: spec=0x{off:02x} hdr={hdr_map.get(name)}")
    if mismatches:
        raise RuntimeError("CSR map drift detected:\n" + "\n".join(mismatches))
    return {"checked_registers": len(spec["registers"]), "mismatches": 0, "status": "EXACT_MATCH"}


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--repo", type=Path, default=Path(__file__).resolve().parents[1])
    ap.add_argument("--model-hex", type=Path, default=None, help="Real Stories260K image.txt")
    ap.add_argument("--ref-tok", type=Path, default=None, help="Expected golden tokens file")
    ap.add_argument("--simv", type=Path, default=None, help="Optional compiled VCS simv_soc binary")
    ap.add_argument("--out-json", type=Path, default=None, help="Optional JSON receipt output")
    args = ap.parse_args()

    csr_res = verify_csr_consistency(args.repo)
    tr = ScriptedHILTransport()
    drv = TaalasHostDriver(tr, args.repo / "sw" / "taalas_csr_map.json")
    drv.probe()
    drv.init_silicon(wdt_cycles=100_000)
    drv.run_mbist(max_addr=31, checkerboard=True)

    pack_meta = None
    if args.model_hex and args.model_hex.exists():
        tmp_bin = args.model_hex.with_suffix(".tala.bin")
        pack_meta = pack_dma_binary(args.model_hex, tmp_bin)
        tmp_bin.unlink(missing_ok=True)
        # Also verify driver CRC helper on first 16 words
        sample_words = []
        with args.model_hex.open("r", encoding="utf-8") as f:
            for i, ln in enumerate(f):
                if i >= 16:
                    break
                sp, addr, hx = ln.split()
                sample_words.append((int(sp), int(addr), int(hx, 16)))
        drv.load_weight_image(sample_words)
    drv.submit_inference(prompt_tokens=[1], answer_len=8, stop_eos=False)
    drv.read_dvfs_telemetry()

    sim_pass = None
    if args.simv and args.simv.exists() and args.model_hex and args.ref_tok:
        cmd = [
            str(args.simv),
            "-no_save",
            f"+MODEL_HEX={args.model_hex}",
            f"+REF_TOK={args.ref_tok}",
        ]
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=360, check=False)
        sim_pass = (proc.returncode == 0) and ("COMMERCIAL_SOC_ALL_TESTS_PASS" in proc.stdout)
        if not sim_pass:
            raise RuntimeError(f"HIL VCS run failed (rc={proc.returncode}):\n{proc.stdout[-2000:]}\n{proc.stderr[-1000:]}")

    receipt = {
        "csr_consistency": csr_res,
        "driver_trace_ops": len(tr.trace),
        "weight_package": pack_meta,
        "hil_vcs_pass": sim_pass,
        "status": "HIL_BRINGUP_PASS",
    }
    print(json.dumps(receipt, indent=2))
    if args.out_json:
        args.out_json.write_text(json.dumps(receipt, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
