"""Compare the SRAM22 KV binding with the logical pair SRAM in VCS."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess


HERE = Path(__file__).resolve().parent
REPO = HERE.parents[2]
RAW_MODEL = REPO / "rtl_v3" / "taalas_sram_6t_banked_macro.sv"


def run(command, log, cwd, env):
    with log.open("w") as output:
        subprocess.run(command, cwd=cwd, env=env, stdout=output,
                       stderr=subprocess.STDOUT, check=True, timeout=300)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--data-model", required=True, type=Path)
    parser.add_argument("--ecc-model", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    args = parser.parse_args()

    work = args.out.resolve()
    work.mkdir(parents=True, exist_ok=False)
    tmp = work / "tmp"
    tmp.mkdir()
    env = os.environ.copy()
    env.update({name: str(tmp) for name in ("TMP", "TMPDIR", "TEMP")})
    pair = re.search(r"^module taalas_kv_pair_sram\b.*?^endmodule\b",
                     RAW_MODEL.read_text(), re.MULTILINE | re.DOTALL)
    if pair is None or pair[0].count("taalas_kv_sram_bank #(") != 2:
        raise ValueError("Could not find both raw banks in the production pair wrapper")
    pair_file = work / "pair_sky130.sv"
    pair_file.write_text(pair[0].replace("module taalas_kv_pair_sram",
                                        "module taalas_kv_pair_sram_sky130").replace(
        "taalas_kv_sram_bank #(", "taalas_kv_sram_bank_sky130 #(") + "\n")

    vendor_models = [args.data_model.resolve(strict=True), args.ecc_model.resolve(strict=True)]
    run(["vcs", "-full64", "-sverilog", "-timescale=1ns/1ps",
         "-cc", env.get("VCS_CC", "gcc"), "-cpp", env.get("VCS_CXX", "g++"),
         "-top", "tb_kv_macro", "-o", str(work / "simv"), *map(str, vendor_models),
         str(RAW_MODEL), str(HERE / "taalas_kv_sram_bank_sky130.sv"),
         str(pair_file), str(HERE / "tb_kv_macro.sv")],
        work / "compile.log", work, env)
    run([str(work / "simv")], work / "sim.log", work, env)
    log = (work / "sim.log").read_text()
    cases = [
        {"rows": int(rows), "cycles": int(cycles), "checked_pairs": int(pairs)}
        for rows, cycles, pairs in re.findall(
            r"^KV_MACRO_CASE rows=(\d+) cycles=(\d+) checked_pairs=(\d+)", log, re.M)
    ]
    if (sorted(case["rows"] for case in cases) != [1024, 2049, 65536]
            or "KV_MACRO_VCS_PASS" not in log or re.search(r"^(Error|Fatal)[-:]", log, re.M)):
        raise ValueError(f"Verification did not pass. Inspect {work / 'sim.log'}")
    (work / "receipt.json").write_text(json.dumps({
        "models": [{"path": str(path), "sha256": hashlib.sha256(path.read_bytes()).hexdigest()}
                   for path in vendor_models],
        "cases": sorted(cases, key=lambda case: case["rows"]),
    }, indent=2) + "\n")
    for case in sorted(cases, key=lambda case: case["rows"]):
        print(f"PASS rows={case['rows']} data_pairs={case['checked_pairs']} cycles={case['cycles']}")


if __name__ == "__main__":
    main()
