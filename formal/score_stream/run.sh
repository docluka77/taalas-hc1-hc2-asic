#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir "$1"
out=$(realpath "$1")
python3 -B formal/score_stream/extract.py "$out/check.sv"
yosys -m slang -p "read_slang --top check $out/check.sv; prep -top check -flatten; async2sync; opt -full; dffunmap; opt_clean; check -assert; write_smt2 -wires $out/check.smt2" > "$out/yosys.log"
for k in assert assume cover;do grep -q "yosys-smt2-$k" "$out/check.smt2";done
for mode in '' -i -c;do
    depth=3
    if [ "$mode" = -c ];then depth=7;fi
    timeout 160 yosys-smtbmc -s bitwuzla --noprogress -t "$depth" $mode -m check --dump-vcd "$out/check$mode.vcd" "$out/check.smt2"
done
