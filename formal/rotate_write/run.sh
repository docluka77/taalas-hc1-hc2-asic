#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir "$1"
out=$(realpath "$1")
python3 -B formal/rotate_write/cut.py >"$out/cut.sv"
cd "$out"
for top in rotate payload;do
    if [ "$top" = rotate ];then depth=64;else depth=3;fi
    yosys -m slang -p "read_slang --top $top cut.sv; prep -top $top -flatten; async2sync; memory_map; opt -full; dffunmap; opt_clean; check -assert; write_smt2 -wires $top.smt2" >"$top.log"
    for prop in assert cover;do grep -q "yosys-smt2-$prop" "$top.smt2";done
    for mode in '' -c;do
        timeout 180 yosys-smtbmc -s bitwuzla --noprogress -t "$depth" $mode -m "$top" "$top.smt2"
    done
done
