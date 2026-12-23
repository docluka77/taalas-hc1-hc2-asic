#!/bin/bash
# Full three-clock RTL check, including the actual RVT clock gate.
set -euo pipefail
R=${P1_REPO:?absolute checkout path}
V=${P1_VECTORS:?absolute reference directory}
ICG=${P1_RVT_TIMING:?combined RVT VCS view}
test ! -e simv_soc && test ! -e compile.log && test ! -e run.log || exit 2
source "$R/scripts/asap7_sim_inputs.sh"
(
    cd "$V"
    sha256sum --check - <<'DIGEST'
e46fffcb74d713bec082ae0781675eeed122bd2d9dfe6dca5417abffe89b85cb  ref.txt
0ebc93a36010266deb91e42189f965d938122466ac5a1a82853e6c6bd7c0bcbb  image.txt
DIGEST
)
test "$(sha256sum "$ICG" | cut -d' ' -f1)" = bb62b9ba6b1b27a3b8a5fc3689952889bc878e6d27a76380e44c5d6e11f6967a
export MAKEFLAGS='-j1 -- SHELL=/bin/bash' VCS_TMPDIR="$TMPDIR"
vcs -full64 -sverilog -timescale=1ns/100fs -negdelay +neg_tchk -xprop=tmerge \
    -cm line+cond+branch+assert -top tb_commercial_soc -o simv_soc \
    +define+TAALAS_STORIES_ASAP7 "$ICG" "${ram_views[@]}" \
    "$R"/rtl_v3/taalas_{reset_sync,async_cdc_fifo,sram_mbist_ctrl,jtag_tap_ctrl,sram_secded_ecc,icg_cell,dvfs_pvt_controller,flash_decode_attention,stories_sram,stories260k_top,stories260k_soc_top}.sv \
    "$R/uvm_tb/vcs/commercial_soc/tb_commercial_soc.sv" >compile.log 2>&1
test -x simv_soc
./simv_soc -no_save -cm line+cond+branch+assert -cm_name mbist_full +MBIST_FULL >partial.log 2>&1
for inject in 0 1; do
    grep -Fx "MBIST_SWEEP inject=$inject reads=81924 writes=81928 partial=4" partial.log
done
grep -Fx 'COMMERCIAL_SOC_T1_T3_PASS (err=0)' partial.log
if grep -q 'ALL_TESTS_PASS' partial.log; then exit 2; fi
python3 -B "$R/sw/run_hil_bringup.py" --simv "$PWD/simv_soc" --model-hex "$V/image.txt" \
    --ref-tok "$V/ref.txt" --out-json live.json --sim-log run.log --coverage
grep -Fx 'COMMERCIAL_SOC_ALL_TESTS_PASS (err=0)' run.log
prop=simv_soc.daidir/xprop.log
grep -A3 'X P R O P' "$prop"
grep -q '/rtl_v3/' "$prop"
if grep -E '/rtl_v3/.* NO ' "$prop"; then exit 3; fi
if grep -Ei ' failed at |Timing violation|^(Fatal|Error)[-:]' partial.log run.log; then exit 4; fi
echo P1_SOC_PASS
urg -dir simv_soc.vdb -format text >urg.log 2>&1
test -s urgReport/dashboard.txt
grep -Eq '^Number of tests: +2[[:space:]]*$' urgReport/dashboard.txt
grep -q 'mbist_full' urgReport/tests.txt
python3 -B "$R/pnr/asap7/check_soc_urg.py" urgReport/hierarchy.txt >soc_macros.json
echo P1_SOC_URG_PASS
