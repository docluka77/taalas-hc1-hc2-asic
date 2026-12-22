#!/usr/bin/env bash
set -euo pipefail
: "${IHP_REF:?ihp-sg13g2/libs.ref}" "${STORIES_MODEL:?model directory}"
I=$(realpath -e "$IHP_REF")
R=$(cd "$(dirname "$0")/.." && pwd -P)
B=$(realpath -m "${1:?new external build directory}")
[[ "$B/" != "$R/"* ]] || exit 2
mkdir "$B"
export TMPDIR="$B" OMP_NUM_THREADS=1 MKL_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1
export STORIES_MODEL=$(realpath -e "$STORIES_MODEL")
export VECTORS="$B"
PY=${PYTHON:-python3}
mkdir "$B"/{c2c,soc}
cd "$R/uvm_tb/vcs/stories_rtl"
"$PY" - <<'PY'
import os
from pathlib import Path
root=Path(os.environ['VECTORS'])
from prepare import image,load,assets
from reference import checkpoint,Fixed
p,t=load()
image(p,root,10)
g=Fixed(checkpoint(assets()/'stories260K.bin'),10)
x=t.bos_id()
assert x==1
with (root/'ref.txt').open('w') as o, (root/'logits.txt').open('w') as l:
    for i in range(8):
        _,v=g.step(x)
        x=int(v.argmax())
        print(x,file=o)
        for a in v: print(int(a),file=l)
PY
wc -l "$B/"{image,logits,ref}.txt; cat "$B/ref.txt"
cd "$B/c2c"
vcs -full64 -sverilog -timescale=1ns/1ps -xprop=tmerge -cm line+cond+branch+assert -top tb_c2c_link_trainer -o simv_link "$R/rtl_hc2/taalas_hc2_c2c_llr_serdes_ctrl.sv" "$R/rtl_hc2/taalas_c2c_link_trainer.sv" "$R/uvm_tb/vcs/c2c_link_trainer/tb_c2c_link_trainer.sv" >compile.log 2>&1
./simv_link -no_save -cm line+cond+branch+assert >run.log 2>&1
grep -Fx 'C2C_LINK_TRAINER_PASS' run.log
grep -F 'sent=96 recvd=96' run.log
if grep -Eq ' failed at |Timing violation|Error-\[' run.log; then exit 1; fi
urg -dir simv_link.vdb -format text >urg.log 2>&1
cd "$B/soc"
vcs -full64 -sverilog -timescale=1ns/1ps -xprop=tmerge -cm line+cond+branch+assert -top tb_commercial_soc +define+TAALAS_STORIES_SG13 -o simv_soc "$I"/sg13g2_stdcell/verilog/{sg13g2_udp,sg13g2_stdcell}.v "$I"/sg13g2_sram/verilog/RM_IHPSG13_1P_{core_behavioral,core_behavioral_bm_bist,4096x16_c3_bm_bist,8192x32_c4}.v "$R"/rtl_v3/taalas_{reset_sync,async_cdc_fifo,sram_mbist_ctrl,jtag_tap_ctrl,sram_secded_ecc,icg_cell,dvfs_pvt_controller,flash_decode_attention,stories_sram,stories260k_top,stories260k_soc_top}.sv "$R/uvm_tb/vcs/commercial_soc/tb_commercial_soc.sv" >compile.log 2>&1
./simv_soc -no_save >partial.log 2>&1
grep -F 'COMMERCIAL_SOC_T1_T3_PASS' partial.log
if grep -q 'ALL_TESTS_PASS' partial.log; then exit 1; fi
"$PY" "$R/sw/run_hil_bringup.py" --simv "$PWD/simv_soc" --model-hex "$B/image.txt" \
  --ref-tok "$B/ref.txt" --out-json live.json --sim-log run.log --coverage
urg -dir simv_soc.vdb -format text >urg.log 2>&1
for x in "$B"/{c2c/simv_link,soc/simv_soc}.daidir/xprop.log; do
    grep -A3 'X P R O P' "$x"
    if grep -E '/rtl_(v3|hc2)/.* NO ' "$x"; then exit 1; fi
done
echo "Functional tests completed. Review timing diagnostics separately in $B/soc/live.json."
