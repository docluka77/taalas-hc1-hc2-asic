#!/usr/bin/env python3
"""Check four MBIST bank indices and four MAC lanes with the installed slang front end."""
import argparse
import os
from pathlib import Path
import re
import subprocess
import tempfile

RTL = Path(__file__).resolve().parents[2] / "rtl_v3"
CHECKS = (("bank_q", "word_ok"), ("bank_q", "final_ok"), ("lane", "mac_ok"))


def one(pattern, text):
    matches = re.findall(pattern, text)
    if len(matches) != 1:
        raise ValueError(f"Expected one RTL expression matching {pattern!r}, found {len(matches)}")
    return matches[0]


def harness(rtl):
    ctrl = (rtl / "taalas_sram_mbist_ctrl.sv").read_text()
    decoder = (rtl / "taalas_stories260k_top.sv").read_text()
    word = one(r"\bobs_word\s*=\s*(sram_dout_flat_i\[[^;]+\]);", ctrl)
    last = one(r"if\s*\(([^;\n]*bank_q[^;\n]*==\s*NUM_BANKS\s*-\s*1)\)", ctrl)
    mac = one(r"\btotal\s*=\s*(completed\[[^;]+\]);", decoder)
    return f"""module index_check(
  input logic [1:0] bank_q, lane,
  input logic [63:0] sram_dout_flat_i,
  input logic [191:0] sums,
  output logic word_ok, final_ok, mac_ok
);
  localparam int NUM_BANKS=4, DATA_W=16, MAC_ROWS=4;
  wire signed [47:0] completed[MAC_ROWS];
  for (genvar i=0; i<4; i++) assign completed[i]=sums[48*i+:48];
  wire [15:0] obs_word = {word};
  wire last = {last};
  wire signed [47:0] total = {mac};
  wire [15:0] expected_word = bank_q==0 ? sram_dout_flat_i[15:0] :
      bank_q==1 ? sram_dout_flat_i[31:16] :
      bank_q==2 ? sram_dout_flat_i[47:32] : sram_dout_flat_i[63:48];
  wire [47:0] expected_mac = lane==0 ? sums[47:0] : lane==1 ? sums[95:48] :
      lane==2 ? sums[143:96] : sums[191:144];
  assign word_ok = obs_word == expected_word;
  assign final_ok = last == (bank_q==3);
  assign mac_ok = total == expected_mac;
endmodule
"""


def run(rtl):
    commands = ["read_slang -j 1 --top index_check index.sv", "prep -top index_check", "check -assert"]
    cases = [(i, sel, signal) for i in range(4) for sel, signal in CHECKS]
    for i, selector, signal in cases:
        # Leave the unrelated selector free, as well as all SRAM and MAC data.
        commands.append(f"sat -set {selector} {i} -prove {signal} 1 -show {selector}")
    with tempfile.TemporaryDirectory(prefix="soc-index-") as tmp:
        work = Path(tmp)
        (work / "index.sv").write_text(harness(rtl))
        (work / "check.ys").write_text("\n".join(commands) + "\n")
        result = subprocess.run([os.environ.get("YOSYS", "yosys"), "-m", "slang", "-s", "check.ys"],
                                cwd=work, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    verdicts = re.findall(r"SAT proof finished.*?(SUCCESS|FAIL)", result.stdout)
    if result.returncode or len(verdicts) != len(cases):
        raise SystemExit("Incomplete Yosys SAT run\n" + result.stdout[-1600:])
    failures = [f"{sel}={i} {signal}" for (i, sel, signal), v in zip(cases, verdicts) if v != "SUCCESS"]
    if failures:
        raise SystemExit("Index proof failed\n" + "\n".join(failures))
    print(f"SOC_INDEX_SAT_PASS {len(cases)}/{len(cases)}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rtl", type=Path, default=RTL, help="RTL directory to check")
    run(parser.parse_args().rtl)
