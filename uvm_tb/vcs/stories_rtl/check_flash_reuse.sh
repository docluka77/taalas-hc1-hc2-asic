#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
mkdir "$1"
cd "$1"
mkdir tmp
export TMPDIR="$PWD/tmp" TMP="$PWD/tmp" TEMP="$PWD/tmp"
vcs -full64 -sverilog -timescale=1ns/1ps -cc "${VCS_CC:-gcc}" -cpp "${VCS_CXX:-g++}" \
    -top tb_flash_reuse "$here/../../../rtl_v3/taalas_flash_decode_attention.sv" \
    "$here/tb_flash_reuse.sv" -o "$PWD/simv" >compile.log 2>&1
./simv +ntb_random_seed=9007 >sim.log 2>&1
grep '^FLASH_REUSE_PASS ' sim.log
if grep -Eq '^(Error|Fatal|Assertion failed)' sim.log; then exit 1; fi
