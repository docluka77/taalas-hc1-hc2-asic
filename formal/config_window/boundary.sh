#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd -P)
mkdir "$1"
cd "$1"
vcs -full64 -sverilog -timescale=1ns/1ps -cc "${VCS_CC:-gcc}" -cpp "${VCS_CXX:-g++}" \
   -top test_config_window +define+TAALAS_STORIES_SG13 +define+FUNCTIONAL \
   "$VIEWS"/RM_IHPSG13_1P_{core_behavioral,core_behavioral_bm_bist,8192x32_c4,4096x16_c3_bm_bist}.v \
   "$root"/rtl_v3/taalas_{flash_decode_attention,stories_sram,stories260k_top}.sv \
   "$root/formal/config_window/boundary.sv" >compile.log 2>&1
./simv >sim.log 2>&1
grep CONFIG_WINDOW_PASS sim.log
