#!/bin/bash
# Use one DUT, one clock and the original reference files only.
set -euo pipefail
R=${P1_REPO:?absolute checkout path}
V=${P1_VECTORS:?absolute reference directory}
test ! -e simv && test ! -e compile.log && test ! -e simulation.log || exit 2
source "$R/scripts/asap7_sim_inputs.sh"
(
    cd "$V"
    sha256sum --check - <<'DIGEST'
e46fffcb74d713bec082ae0781675eeed122bd2d9dfe6dca5417abffe89b85cb  ref.txt
0ebc93a36010266deb91e42189f965d938122466ac5a1a82853e6c6bd7c0bcbb  image.txt
9b2c57551674154ae9ec54921bd7e0b5cd1f6b1aaa3fdf0cd7ee6cfee86e1ec5  logits.txt
DIGEST
)
export MAKEFLAGS=-j1 VCS_TMPDIR="$TMPDIR"
rtl="$R/rtl_v3"
vcs -full64 -sverilog -timescale=1ns/100fs +define+TAALAS_STORIES_ASAP7 \
  -top tb_asap7_logits -o simv "${ram_views[@]}" "$rtl/taalas_sram_secded_ecc.sv" \
  "$rtl/taalas_stories_sram.sv" "$rtl/taalas_flash_decode_attention.sv" \
  "$rtl/taalas_stories260k_top.sv" "$R/uvm_tb/vcs/stories_rtl/tb_asap7_logits.sv" >compile.log 2>&1 || { tail -16 compile.log; exit 1; }
test -x simv
./simv -no_save "+IMG=$V/image.txt" "+TOK=$V/ref.txt" "+SCORES=$V/logits.txt" >simulation.log 2>&1 || { tail -12 simulation.log; exit 1; }
grep -E '^ASAP7_LOGITS_PASS words=58905 tokens=8 logits=4096 blocked_cycles=8704$' simulation.log
if grep -Ei '(^Error[-:]|^Fatal[-:]|Timing violation)' simulation.log;then exit 2;fi
echo P1_RTL_PASS
