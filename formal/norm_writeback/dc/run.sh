#!/usr/bin/env bash
# Supply an absolute NORM_DB path to a mapped technology library.
set -euo pipefail
cd "$(dirname "$0")/../../.."
test -f "${NORM_DB:?set an absolute path to your target .db}"
test "${NORM_DB:0:1}" = /
here=$PWD/formal/norm_writeback/dc
src=$PWD/rtl_v3/taalas_stories260k_top.sv
mkdir "$1"
cd "$1"
mkdir work
python3 -B "$here/extract.py" "$src"
dc_shell -f "$here/dc.tcl" >dc.log 2>&1
grep -qx DC_COMPLETE dc.log
test -s norm_mapped.v
if grep -q '^Error:' dc.log;then exit 2;fi
fm_shell -f "$here/fm.tcl" >fm.log 2>&1
grep -q '^Verification SUCCEEDED' fm.log
grep -qx 'FM_RESULT 1' fm.log
grep 'Passing compare points' fm.log
