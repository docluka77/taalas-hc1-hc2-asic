#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir "$1"
out=$(realpath "$1")
python3 -B formal/act_writeback/check.py "$out/act.sv"
yosys -m slang -p "read_slang --top check $out/act.sv; prep -top check -flatten; async2sync; opt; dffunmap; opt_clean; check -assert; write_smt2 -wires $out/act.smt2" > "$out/yosys.log"
for prop in assert cover;do grep -q "yosys-smt2-$prop" "$out/act.smt2";done
for mode in '' -c;do
    timeout 180 yosys-smtbmc -s bitwuzla --noprogress -t 194 $mode -m check --dump-vcd "$out/act$mode.vcd" "$out/act.smt2"
done
