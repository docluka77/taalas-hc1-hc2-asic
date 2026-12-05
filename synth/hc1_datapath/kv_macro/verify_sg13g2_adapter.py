"""Verify the packed IHP raw KV bank with the upstream macro models in VCS."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re

from verify_adapter import HERE, REPO, run


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--views", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    models = [
        (args.views / name).resolve(strict=True)
        for name in (
            "RM_IHPSG13_1P_8192x32_c4.v",
            "RM_IHPSG13_1P_4096x16_c3_bm_bist.v",
            "RM_IHPSG13_1P_core_behavioral.v",
            "RM_IHPSG13_1P_core_behavioral_bm_bist.v",
        )
    ]

    work = args.out.resolve()
    work.mkdir(parents=True, exist_ok=False)
    tmp = work / "tmp"
    tmp.mkdir()
    env = os.environ.copy()
    env.update({name: str(tmp) for name in ("TMP", "TMPDIR", "TEMP")})
    run(
        ["vcs", "-full64", "-sverilog", "-timescale=1ns/1ps", "+define+FUNCTIONAL",
         "-cc", env.get("VCS_CC", "gcc"), "-cpp", env.get("VCS_CXX", "g++"),
         "-top", "tb_kv_macro_sg13g2", "-o", str(work / "simv"),
         str(REPO / "rtl_v3" / "taalas_kv_sram_bank_sg13g2.sv"),
         str(HERE / "tb_kv_macro_sg13g2.sv"), *map(str, models)],
        work / "compile.log", work, env,
    )
    run([str(work / "simv")], work / "sim.log", work, env)

    log = (work / "sim.log").read_text()
    cases = sorted(
        (int(rows), int(words)) for rows, words in re.findall(
            r"^KV_SG13G2_CASE rows=(\d+) checked_words=(\d+)$", log, re.M
        )
    )
    if (
        [rows for rows, _ in cases] != [1, 4097, 8193, 65536]
        or "KV_SG13G2_VCS_PASS" not in log
        or re.search(r"^(Error|Fatal)[-:]|ERROR: A_DLY", log, re.M)
    ):
        raise ValueError(f"Verification did not pass. Inspect {work / 'sim.log'}")
    (work / "receipt.json").write_text(json.dumps({
        "cases": [{"rows": rows, "words": words} for rows, words in cases],
        "models": [
            {"path": str(path), "sha256": hashlib.sha256(path.read_bytes()).hexdigest()}
            for path in models
        ],
    }, indent=2) + "\n")
    for rows, words in cases:
        print(f"PASS rows={rows} words={words}")


if __name__ == "__main__":
    main()
