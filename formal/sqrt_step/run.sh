#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=${1:?new directory}
mkdir "$out"
out=$(realpath "$out")
sed -n '/^module taalas_sqrt_step(/,/^endmodule/p' rtl_v3/taalas_stories260k_top.sv >"$out/dut.sv"
yosys -m slang -p "read_slang --top check $out/dut.sv formal/sqrt_step/check.sv; prep -top check -flatten; async2sync; dffunmap; opt_clean; check -assert; write_smt2 -wires $out/proof.smt2"
for kind in assume assert cover;do grep -q "yosys-smt2-$kind" "$out/proof.smt2";done
yosys-smtbmc -s bitwuzla -t 3 --noprogress -m check "$out/proof.smt2"
yosys-smtbmc -s bitwuzla -t 3 -c --noprogress -m check "$out/proof.smt2"
