#!/usr/bin/env bash
# Independent TT negative control at the original clock and annotation precision.
set -euo pipefail
flow=$(dirname "$(realpath "$0")")
cd "${POST_INPUT:?}"
mkdir probe_tt
cd probe_tt
export TMPDIR="$PWD" TMP="$PWD" TEMP="$PWD" XDG_CACHE_HOME="$PWD" MAKEFLAGS=-j1
# Start on the removal side of the measured TT clock edge on this route.
sed 's/for (int ps=0;ps<600;ps+=2)/for (int ps=238;ps>=0;ps-=2)/' "$flow/tb_mbist_post.sv" >tb.sv
grep -q 'int ps=238' tb.sv
vcs -full64 -sverilog -timescale=1ns/100fs -negdelay +neg_tchk +sdfverbose -debug_access+all \
    -top tb_mbist_post -sdf "max:tb_mbist_post.dut:$PWD/../gls_tt/vcs.sdf" \
    ../gls_tt/timing.v ../gls_tt/dut.v tb.sv >compile.log 2>&1 || { tail -12 compile.log; exit 1; }
./simv -no_save +sdfverbose +HALF_NS=0.300 +REMOVAL_PROBE >probe.log 2>&1 || echo "$?" >probe.status
grep -m2 -E '[$]recrem|RECOVERY_REMOVAL_EVENT' probe.log
grep -q 'RECOVERY_REMOVAL_EVENT' probe.log
