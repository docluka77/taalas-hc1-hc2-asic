set -euo pipefail
flow=$(dirname "$(realpath "$0")")
c=$1
case "$c" in ss|tt) sel=max;;ff) sel=min;;*) exit 2;; esac
export TMPDIR=$PWD TEMP=$PWD TMP=$PWD MAKEFLAGS=-j1
python3 -B "$flow/mb600_sdf.py" "$POST_INPUT/sta_$c/routed.sdf" "$POST_ROUTE/routed.v" "$ASAP7/verilog/asap7_rvt_vcs_timing.v"
vcs -full64 -sverilog -timescale=1ns/100fs -negdelay +neg_tchk +sdfverbose -debug_access+all -top tb_mbist_post -sdf "$sel:tb_mbist_post.dut:$PWD/vcs.sdf" timing.v dut.v "$flow/tb_mbist_post.sv" >compile.log 2>&1 || { tail -12 compile.log; exit 1; }
