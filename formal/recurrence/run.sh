#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir "$1"
out=$(realpath "$1")
python3 -B formal/recurrence/extract.py >"$out/cut.sv"
cd "$out"
yosys -m slang -p 'read_slang --top arithmetic cut.sv; prep -top arithmetic -flatten; async2sync; memory_map; opt -full; dffunmap; opt_clean; check -assert; write_smt2 -wires cut.smt2' >cut.log
for prop in assert cover;do grep -q "yosys-smt2-$prop" cut.smt2;done
for mode in '' -c;do
    timeout 120 yosys-smtbmc -s bitwuzla --noprogress -t 6 $mode -m arithmetic cut.smt2
done
