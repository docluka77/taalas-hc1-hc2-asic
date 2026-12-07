#!/usr/bin/env bash
# Run against the exact wrapper emitted by stories_map.py.
set -euo pipefail
views=$(realpath "$1")
boundary=$(realpath "$2")
tb=$(realpath "$(dirname "$0")/tb_boundary.sv")
mkdir "$3"
cd "$3"
mkdir tmp
export TMPDIR="$PWD/tmp" TMP="$PWD/tmp" TEMP="$PWD/tmp"
vcs -full64 -sverilog -timescale=1ns/1ps -top tb_boundary +define+FUNCTIONAL \
    -cc "${VCS_CC:-gcc}" -cpp "${VCS_CXX:-g++}" "+incdir+$views" \
    "$views"/sg13g2_stdcell.v "$views"/RM_IHPSG13_1P_{core_behavioral,core_behavioral_bm_bist,8192x32_c4,4096x16_c3_bm_bist}.v \
    "$boundary" "$tb" -o "$PWD/simv" > compile.log 2>&1
./simv +ntb_random_seed=8820 > sim.log 2>&1
grep '^BOUNDARY_PASS checks=16914$' sim.log
