"""Check that a passing four-position partition simulation catches a single bad bit.

Run the original executable with isolated copies of the small vector files.
Do not modify the positive workload, simulator or hardware.
"""
import argparse
import json
from pathlib import Path
import re
import subprocess


def run(build, out):
    receipts = list(build.glob("partition*_receipt.json"))
    if len(receipts) != 1:
        raise ValueError("Expected one verified partition build")
    evidence = json.loads(receipts[0].read_text())
    depth = evidence["layer_count"]
    if depth not in (8, 32) or evidence["positions_per_user"] != 4:
        raise ValueError("Use a passing 64-user, four-position bring-up only")
    logs = list(build.glob("*/sim.log"))
    if len(logs) != 1 or "[NEW_UVM_PASS]" not in logs[0].read_text():
        raise ValueError("Missing passing baseline")
    out.mkdir(parents=True, exist_ok=False)
    # Select the last request to check a full pipeline before each mutation.
    # The link file starts with a count. The layer files start at token zero.
    mutations = [
        # In this fixture the input LSB survives the residual path. The
        # first norm rounds it away, so the divergence is at tile output.
        ("ingress_data", "link.hex", 256, 2, 0, "LAYER_BITS"),
        ("final_k", f"layer_{depth-1:02d}.hex", 255, 4, 0, "KV_BITS"),
        ("egress_destination", "link.hex", 256, 3, 110, "C2C_BITS"),
    ]
    for name, file, line, column, bit, expected in mutations:
        case = out / name
        case.mkdir()
        for source in build.glob("*.hex"):
            lines = source.read_text().splitlines()
            if source.name == file:
                fields = lines[line].split()
                value = int(fields[column], 16) ^ (1 << bit)
                fields[column] = f"{value:0{len(fields[column])}x}"
                lines[line] = " ".join(fields)
            (case/source.name).write_text("\n".join(lines)+"\n")
        cmd = [str(build/"simv"), "+UVM_TESTNAME=partition8_test", "+ntb_random_seed=81024",
               "+UVM_VERBOSITY=UVM_LOW", f"+VECTORS={case}"]
        with (case/"sim.log").open("w") as log:
            rc = subprocess.run(cmd, cwd=case, stdout=log, stderr=subprocess.STDOUT,
                                timeout=300, check=False).returncode
        text = (case/"sim.log").read_text(errors="replace")
        found = re.findall(r"^UVM_(?:FATAL|ERROR) [^\n]*?\[([^\]]+)\]", text, re.M)
        if rc not in (0, 1) or found != [expected] or "[NEW_UVM_PASS]" in text:
            raise RuntimeError(f"{name} expected {expected}, observed {found}, rc {rc}")
        print(depth, name, expected, "EXPECTED_FAIL", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("build", type=Path)
    parser.add_argument("out", type=Path)
    args = parser.parse_args()
    run(args.build.resolve(strict=True), args.out.resolve())
