#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir "$1"
out=$(realpath "$1")
test "$(z3 formal/norm_writeback/decompose.smt2)" = unsat
python3 -B formal/norm_writeback/contract.py "$out/check.sv"
yosys -m slang -p "read_slang --top check $out/check.sv; prep -top check -flatten; async2sync; opt; dffunmap; opt_clean; check -assert; write_smt2 -wires $out/check.smt2" > "$out/yosys.log"
for kind in assert assume cover;do grep -q "yosys-smt2-$kind" "$out/check.smt2";done
for mode in '' -c;do
    timeout 160 yosys-smtbmc -s bitwuzla --noprogress -t 74 $mode -m check --dump-vcd "$out/check$mode.vcd" "$out/check.smt2"
done
