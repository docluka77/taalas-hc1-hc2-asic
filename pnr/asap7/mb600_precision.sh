#!/usr/bin/env bash
# Independent finer-precision replay of the same SDF. Never substitute this for 100fs.
set -euo pipefail
flow=$(dirname "$(realpath "$0")")
cd "${POST_INPUT:?}"
for c in ss tt ff; do
  echo "$(date -Is) fine $c"
  mkdir "fine_$c"
  (
    cd "fine_$c"
    export TMPDIR="$PWD" TMP="$PWD" TEMP="$PWD" XDG_CACHE_HOME="$PWD" MAKEFLAGS=-j1
    case "$c" in ss|tt) sel=max;;ff) sel=min;;esac
    src="../gls_$c"
    sed 's|1ns/100fs|1ns/1fs|g' "$src/timing.v" >timing.v
    sed 's|1ns/100fs|1ns/1fs|g' "$flow/tb_mbist_post.sv" >tb.sv
    vcs -full64 -sverilog -timescale=1ns/1fs -negdelay +neg_tchk +sdfverbose -debug_access+all \
        -top tb_mbist_post -sdf "$sel:tb_mbist_post.dut:$PWD/$src/vcs.sdf" \
        timing.v "$src/dut.v" tb.sv >compile.log 2>&1 || { tail -12 compile.log; exit 1; }
    grep -E '^(Warning|Error)' compile.log|sort|uniq -c | head -12 || :
    rc=0
    ./simv -no_save +sdfverbose +HALF_NS=0.300 >run.log 2>&1 || rc=$?
    echo "$rc" >status
    grep -E 'MBIST_POST_PASS|Fatal|[Tt]iming violation' run.log |tail -4 || :
    test "$rc" -eq 0
    grep -q MBIST_POST_PASS run.log
    ! grep -Eq 'Fatal|[Tt]iming violation|Error-' run.log || exit 1
  )
done
date -Is
