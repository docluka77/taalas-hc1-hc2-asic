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
import tempfile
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
    names = {reg["name"] for reg in spec["registers"]}
    if len(names) != len(spec["registers"]) or names != set(hdr_map) or names != set(rtl_map):
        mismatches.append("CSR names differ or the source map contains duplicates")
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
    ap.add_argument("--coverage", action="store_true", help="Collect VCS line/condition/branch/assert metrics")
    ap.add_argument("--sim-log", type=Path, help="Keep full combined VCS output in a new file")
    args = ap.parse_args()
    if args.simv and not (args.model_hex and args.ref_tok):
        ap.error("--simv requires --model-hex and --ref-tok")
    if (args.ref_tok or args.sim_log or args.coverage) and not args.simv:
        ap.error("--ref-tok, --sim-log and --coverage require --simv")
    for path in (args.model_hex, args.ref_tok, args.simv):
        if path and not path.is_file():
            ap.error(f"Missing input {path}")
    if args.ref_tok:
        tokens = args.ref_tok.read_text().split()
        if len(tokens) < 8 or any(not t.isdecimal() or int(t) >= 512 for t in tokens[:8]):
            ap.error("Expected eight valid Stories260K reference IDs")

    csr_res = verify_csr_consistency(args.repo)
    tr = ScriptedHILTransport()
    drv = TaalasHostDriver(tr, args.repo / "sw" / "taalas_csr_map.json")
    drv.probe()
    drv.init_silicon(wdt_cycles=100_000)
    drv.run_mbist(max_addr=31, checkerboard=True)

    pack_meta = None
    if args.model_hex:
        with tempfile.TemporaryDirectory() as tmp:
            pack_meta = pack_dma_binary(args.model_hex, Path(tmp) / "image.tala.bin")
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
    timing_messages = None
    if args.simv:
        cmd = [str(args.simv.resolve()), "-no_save", f"+MODEL_HEX={args.model_hex}",
               f"+REF_TOK={args.ref_tok}"]
        if args.coverage:
            cmd.extend(["-cm", "line+cond+branch+assert"])
        # The foundry model can emit gigabytes of timing diagnostics. Keep
        # the transcript on disk and report these separately from function.
        with (args.sim_log.open("x+b") if args.sim_log else tempfile.TemporaryFile()) as log:
            proc = subprocess.run(cmd, stdout=log, stderr=subprocess.STDOUT, timeout=360, check=False)
            log.seek(0)
            timing_messages = 0
            tests, observed = [], []
            verdict = False
            assertion_failures = 0
            for line in log:
                assertion_failures += line.count(b" failed at ")
                timing_messages += line.count(b"Timing violation")
                if line.startswith(b"=== T"):
                    tests.append(line.split(b":")[0])
                if line.startswith(b"  [TOK "):
                    observed.append(int(line.split(b" tok=")[1].split()[0]))
                if line.strip() == b"COMMERCIAL_SOC_ALL_TESTS_PASS (err=0)":
                    verdict = True
            sim_pass = (proc.returncode == 0 and verdict and not assertion_failures and
                        tests == [f"=== T{i}".encode() for i in range(1, 9)] and
                        observed == list(map(int, tokens[:8])))
            if not sim_pass:
                log.seek(max(0, log.tell() - 2000))
                raise RuntimeError(f"HIL VCS failed (rc={proc.returncode}, tests={tests}, "
                                   f"assertion_failures={assertion_failures}, tokens={observed}):\n{log.read().decode(errors='replace')}")

    receipt = {
        "csr_consistency": csr_res,
        "driver_trace_ops": len(tr.trace),
        "weight_package": pack_meta,
        "hil_vcs_pass": sim_pass,
        "vcs_timing_violation_messages": timing_messages,
        "status": "HIL_BRINGUP_PASS",
    }
    print(json.dumps(receipt, indent=2))
    if args.out_json:
        args.out_json.write_text(json.dumps(receipt, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
