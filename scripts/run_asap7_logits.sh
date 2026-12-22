#!/usr/bin/env bash
# Functional RTL regression. Omit all reference data from the DUT interface.
set -euo pipefail
R=$(cd "$(dirname "$0")/.." && pwd -P)
V=$(realpath -e "${1:?directory with image.txt, ref.txt, logits.txt}")
B=$(realpath -m "${2:?fresh build directory}")
[[ "$B/" != "$R/"* ]] || exit 2
source "$R/scripts/asap7_sim_inputs.sh"
mkdir "$B"
cd "$B"
export TMPDIR="$B"
vcs -full64 -sverilog -timescale=1ns/100fs -xprop=tmerge -top tb_asap7_logits \
    +define+TAALAS_STORIES_ASAP7 "${ram_views[@]}" \
    "$R"/rtl_v3/taalas_{flash_decode_attention,stories_sram,stories260k_top}.sv \
    "$R/uvm_tb/vcs/stories_rtl/tb_asap7_logits.sv" >compile.log 2>&1
./simv -no_save "+IMG=$V/image.txt" "+TOK=$V/ref.txt" "+SCORES=$V/logits.txt" >run.log 2>&1
if grep -Eq ' failed at |Timing violation|^Fatal:|Error-\[' run.log; then exit 1; fi
grep -Fx 'ASAP7_LOGITS_PASS words=58905 tokens=8 logits=4096 blocked_cycles=8704' run.log
# Some VCS runtimes exit zero on $fatal. Require the exact failure
# signature and the absence of a pass marker on the corrupted vector.
awk 'NR==318 { $0 = ($0==1000000000 ? 1000000001 : 1000000000) } { print }' "$V/logits.txt" >altered_logits.txt
rc=0
./simv -no_save "+IMG=$V/image.txt" "+TOK=$V/ref.txt" "+SCORES=$B/altered_logits.txt" >reject.log 2>&1 || rc=$?
grep -F 'Logit mismatch index=317 id=317 ' reject.log
if grep -q ASAP7_LOGITS_PASS reject.log; then exit 1; fi
echo "Negative control detected at index 317 (simulator exit $rc)"
