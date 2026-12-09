#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
mkdir "$1"
cd "$1"
mkdir tmp
export TMPDIR="$PWD/tmp" TMP="$PWD/tmp" TEMP="$PWD/tmp"
vcs -full64 -sverilog -timescale=1ns/1ps -cc "${VCS_CC:-gcc}" -cpp "${VCS_CXX:-g++}" \
    -top tb_mac_groups "$here/../../../rtl_v3/taalas_stories_sram.sv" "$here/tb_mac_groups.sv" > compile.log 2>&1
./simv +ntb_random_seed=8821 > sim.log 2>&1
grep '^MAC_GROUPS_PASS beats=4096 held=' sim.log
