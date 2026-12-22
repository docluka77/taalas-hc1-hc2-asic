#!/usr/bin/env bash
# Use the checked-out ORFS platform and a fresh directory per head width.
set -euo pipefail
: "${ASAP7:?ORFS flow/platforms/asap7}" "${STORIES_MODEL:?model directory}"
A=$(realpath -e "$ASAP7")
export STORIES_MODEL=$(realpath -e "$STORIES_MODEL")
PY=${PYTHON:-python3}
R=$(cd "$(dirname "$0")/.." && pwd -P)
T="$R/uvm_tb/vcs/stories_rtl"
bits=${1:?8 or 10}
[[ "$bits" == 10 || "$bits" == 8 ]] || exit 2
B=$(realpath -m "${2:?new external build directory}")
[[ "$B/" != "$R/"* ]] || exit 2
source "$R/scripts/asap7_sim_inputs.sh"
mkdir "$B"
cd "$B"
export TMPDIR="$B" OMP_NUM_THREADS=1 MKL_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1
printf '{"rows":4,"head_bits":%s,"platform":"ASAP7 RTL with 128-bit behavioral adapters","orfs":"67451f6d240b9b2f66367c4e80b6fbc99d8d62b9"}\n' "$bits" >hardware.json
"$PY" "$T/prepare.py" "$B"
vcs -full64 -sverilog -ntb_opts uvm-1.2 -timescale=1ns/1ps -top tb_stories +define+STORIES_ROWS=4+STORIES_BITS=$bits+TAALAS_STORIES_ASAP7 "${ram_views[@]}" "$R"/rtl_v3/taalas_{flash_decode_attention,stories_sram,stories260k_top}.sv "$T/tb.sv" >compile.log 2>&1 || { tail -26 compile.log; exit 1; }
i=0
for c in smoke greedy long quality; do
 d="$B/0$((i+1))_stories_test_$((8600+i))"; mkdir -p "$d"; cd "$d";
 "$B/simv" -no_save +UVM_TESTNAME=stories_test +ntb_random_seed=$((8600+i)) +UVM_VERBOSITY=UVM_LOW "+ROOT=$B" "+CASE=$c" >sim.log 2>&1 || { tail -20 sim.log; exit 1; }
 grep -E 'STORIES_SCOREBOARD|NEW_UVM_PASS|UVM_FATAL :' sim.log | tail -3
 if grep -Eq ' failed at |UVM_(ERROR|FATAL) : +[1-9]' sim.log; then exit 1; fi
 grep -q 'NEW_UVM_PASS' sim.log || { tail -18 sim.log; exit 1; }
 i=$((i+1))
done
cd "$B"; "$PY" "$T/check.py" "$B" | tee report.log
