#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir "$1"
out=$(realpath "$1")
python3 -B formal/recurrence/stress.py >"$out/stress.sv"
cd "$out"
vcs -full64 -sverilog -timescale=1ns/1ps -top stress stress.sv >compile.log 2>&1
./simv +ntb_random_seed=9335 >sim.log 2>&1
grep '^HISTORY_MAC_PASS 327680 8192 8192' sim.log
