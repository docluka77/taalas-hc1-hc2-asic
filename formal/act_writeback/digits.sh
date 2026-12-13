#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir "$1"
out=$(realpath "$1")
python3 -B formal/act_writeback/digits.py "$out"
cd "$out"
yosys -m slang -p "read_slang --top check digits.sv; prep -top check -flatten; async2sync; opt_clean; check -assert; write_smt2 -wires check.smt2" >yosys.log
test "$(grep -c '^; yosys-smt2-assert' check.smt2)" -ge 9
timeout 120 yosys-smtbmc -s bitwuzla --noprogress -t 1 -m check check.smt2
vcs -full64 -sverilog -cc "${VCS_CC:-gcc}" -cpp "${VCS_CXX:-g++}" -top arith arith.sv > compile.log 2>&1
./simv +ntb_random_seed=9334 >arith.log 2>&1
grep '^WEIGHT_SUM_PASS 327680' arith.log
