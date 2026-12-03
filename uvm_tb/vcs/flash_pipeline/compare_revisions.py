"""Check the old and pipelined Flash RTL on identical, cycle-aligned stimuli."""
import argparse
import hashlib
import os
from pathlib import Path
import re
import subprocess
import sys

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[2]
RTL = "rtl_v3/taalas_flash_decode_attention.sv"


def simulate(work, revision, latency):
    work.mkdir()
    commit = subprocess.check_output(
        ["git", "rev-parse", revision + "^{commit}"], cwd=REPO, text=True
    ).strip()
    source = subprocess.check_output(["git", "show", commit + ":" + RTL], cwd=REPO)
    (work / "flash.sv").write_bytes(source)
    env = dict(os.environ, TMPDIR=str(work), TMP=str(work), TEMP=str(work))
    compile_cmd = [
        "vcs", "-full64", "-sverilog", "-timescale=1ns/1ps", "-ntb_opts", "uvm-1.2",
        "-cc", env.get("VCS_CC", "gcc"), "-cpp", env.get("VCS_CXX", "g++"),
        "-top", "tb_flash_pipeline", "flash.sv", str(HERE / "tb.sv"),
    ]
    if b"function automatic division_t first_pair" in source:
        compile_cmd.insert(-2, "+define+FIRST_PAIR")
    if b"prior_acc_q" in source:
        compile_cmd.insert(-2, "+define+RETIMED_ACC")
    if latency == 10:
        compile_cmd.insert(-2, "+define+CHECK_DIVISION")
    sim_cmd = [
        "./simv", "+UVM_TESTNAME=flash_pipeline_test", "+ntb_random_seed=88103",
        f"+LATENCY={latency}", "+TRACE=trace.txt",
    ]
    for command, name in [(compile_cmd, "compile.log"), (sim_cmd, "sim.log")]:
        with (work / name).open("w") as log:
            subprocess.run(command, cwd=work, env=env, stdout=log, stderr=subprocess.STDOUT,
                           timeout=1200, check=True)
    log = (work / "sim.log").read_text()
    clean = all(re.search(r"^UVM_" + key + r"\s*:\s*0\s*$", log, re.M)
                for key in ("ERROR", "FATAL"))
    sys.path.insert(0, str(HERE.parent))
    from run import SIM_FAILURE
    if not clean or "[NEW_UVM_PASS]" not in log or SIM_FAILURE.search(log):
        raise RuntimeError(f"Inspect {work / 'sim.log'}")
    print(commit, *re.findall(r"^FLASH_RATE .*", log, re.M), sep="\n", flush=True)
    return work / "trace.txt"


def compare(before, after):
    # Completion latency changes the interleaving of S and Y records.
    # Keep every timestamp and the original order within each channel.
    traces = [path.read_bytes().splitlines(keepends=True) for path in (before, after)]
    for tag, count in [(b"S ", 141253), (b"Y ", 774)]:
        left, right = [[line for line in trace if line.startswith(tag)] for trace in traces]
        if len(left) != count or left != right:
            raise RuntimeError(f"Trace mismatch on {tag!r} in {before} and {after}")
        print(tag.decode().strip(), count, hashlib.sha256(b"".join(left)).hexdigest())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--before", required=True, help="reference revision")
    parser.add_argument("--after", required=True, help="ten-cycle pipelined revision")
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--before-latency", type=int, choices=(2, 10), default=2)
    args = parser.parse_args()
    root = args.out.resolve()
    root.mkdir(parents=True, exist_ok=False)
    before = simulate(root / "before", args.before, args.before_latency)
    after = simulate(root / "after", args.after, 10)
    compare(before, after)


if __name__ == "__main__":
    main()
