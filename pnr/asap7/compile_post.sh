#!/usr/bin/env bash
set -euo pipefail
R=${POST_REPO:?}
A=${ASAP7:?}
corner=$1
case "$corner" in ss|tt) sel=max;; ff) sel=min;; *) exit 2;; esac
export TMPDIR=$PWD TMP=$PWD TEMP=$PWD MAKEFLAGS=-j1
args=(-debug_access+all)
case "$POST_MODE" in
    mbist) top=tb_mbist_post; tb="$R/pnr/asap7/$top.sv" ;;
    stories)
        top=tb_asap7_logits
        tb="$R/uvm_tb/vcs/stories_rtl/$top.sv"
        source "$R/scripts/asap7_sim_inputs.sh"
        args+=(+define+TAALAS_MAPPED +define+TAALAS_POST_ROUTE "${ram_views[@]}")
        ;;
    *) exit 2 ;;
esac
sdf="$POST_INPUT/sta_$corner/routed.sdf"
test -s "$sdf"
vcs -full64 -sverilog -timescale=1ns/100fs -override_timescale=1ns/100fs \
    -negdelay +neg_tchk +sdfverbose -top "$top" \
    -sdf "$sel:$top.dut:$sdf" "$A/verilog/asap7_rvt_vcs_timing.v" \
    "${args[@]}" "$POST_ROUTE/routed.v" "$tb" >compile.log 2>&1 || { tail -18 compile.log; exit 1; }
