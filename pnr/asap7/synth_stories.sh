#!/usr/bin/env bash
# Run from the repo, with a new build directory outside Git.
set -euo pipefail
: "${ASAP7:?point to ORFS flow/platforms/asap7}"
R=$(cd "$(dirname "$0")/../.." && pwd -P)
A=$(realpath -e "$ASAP7")
out=$(realpath -m "${1:?new output directory required}")
[[ "$out/" != "$R/"* && "$out$A$R" != *[[:space:]]* ]] || exit 2
case ${2:-map} in map|elaborate|prepare) ;; *) exit 2 ;; esac
mkdir "$out"
cd "$out"
export TMPDIR="$out" OMP_NUM_THREADS=1
# ABC needs a single mapping library. Preserve each individual file for STA.
python3 -B - "$A" <<'PY'
from pathlib import Path
import gzip, re, sys
platform = Path(sys.argv[1])
files = platform/'lib/NLDM'
blocks = []
for group in ('SIMPLE','INVBUF','AO','OA','SEQ'):
    src, = files.glob(f'asap7sc7p5t_{group}_RVT_SS_nldm_*.lib*')
    data = gzip.open(src,'rt').read() if src.suffix == '.gz' else src.read_text()
    first = re.search(r'(?m)^\s*cell\s*\(',data).start()
    if not blocks:
        blocks.append(data[:first])
    blocks.append(data[first:data.rindex('}')])
merged = '\n'.join(blocks)+'\n}\n'
names = re.findall(r'(?m)^\s*cell\s*\(([^)]+)\)',merged)
if len(names) != len(set(names)) or len(names) < 100:
    raise ValueError('incomplete or duplicate SS cells')
Path('ss.lib').write_text(merged)
# Only the 39-bit RAM lacks a black-box .sv in the pinned platform.
Path('ram39.sv').write_text("""(* blackbox *) module fakeram7_2048x39(
    output wire [38:0] rd_out, input wire [10:0] addr_in, input wire we_in,
    input wire [38:0] wd_in, input wire clk, ce_in);
endmodule
""")
PY
echo 'strash; dc2; strash; &get -n; &nf -D 1400; &put; buffer -p -N 10; upsize -D 1400; dnsize -D 1400' >map.abc
printf 'set_driving_cell BUFx2_ASAP7_75t_R\nset_load 10\n' >drive.constr
if [[ ${2:-map} == prepare ]]; then exit 0; fi
cat >synth.ys <<YS
read_slang --top taalas_stories260k_top -G HEAD_BITS=10 -G MAC_ROWS=4 -D TAALAS_STORIES_ASAP7 ram39.sv $A/verilog/fakeram7_256x32.sv $A/verilog/fakeram_2048x128.sv $A/verilog/fakeram_512x128.sv $R/rtl_v3/taalas_sram_secded_ecc.sv $R/rtl_v3/taalas_stories_sram.sv $R/rtl_v3/taalas_flash_decode_attention.sv $R/rtl_v3/taalas_stories260k_top.sv
hierarchy -check -top taalas_stories260k_top
flatten
select -assert-count 17 t:fakeram_2048x128
select -assert-count 8 t:fakeram_512x128
select -assert-count 20 t:fakeram7_2048x39
select -assert-count 8 t:fakeram7_256x32
select -assert-count 20 t:\$check
tee -o elaborate.rpt stat
tee -o fakeram7_2048x39.names select -list t:fakeram7_2048x39
tee -o fakeram7_256x32.names select -list t:fakeram7_256x32
tee -o fakeram_2048x128.names select -list t:fakeram_2048x128
tee -o fakeram_512x128.names select -list t:fakeram_512x128
YS
if [[ ${2:-map} == elaborate ]]; then
    yosys -m slang -s synth.ys >synth.log 2>&1 || { tail -20 synth.log; exit 1; }
    grep fakeram elaborate.rpt
    exit 0
fi
cat >>synth.ys <<YS
# These are simulation/formal monitors, never physical cells. Count
# them at elaboration before dropping them from the fabrication netlist.
chformal -remove
synth -top taalas_stories260k_top -flatten -noabc
dfflegalize -cell \$_DFF_P_ 01 -cell \$_DFF_N_ 01 -cell \$_DFF_PN0_ 01 -cell \$_DFF_PN1_ 01 -cell \$_DFFSR_PNN_ 01
techmap -map $R/pnr/asap7/asap7_dff_techmap.v
opt_clean -purge
abc -script $out/map.abc -constr $out/drive.constr -D 1400 -liberty $out/ss.lib -dont_use *x1p*_ASAP7* -dont_use *xp*_ASAP7* -dont_use SDF* -dont_use ICG*
opt_clean -purge
hilomap -singleton -hicell TIEHIx1_ASAP7_75t_R H -locell TIELOx1_ASAP7_75t_R L
setundef -zero
opt_clean -purge
select -assert-count 17 t:fakeram_2048x128
select -assert-count 8 t:fakeram_512x128
select -assert-count 20 t:fakeram7_2048x39
select -assert-count 8 t:fakeram7_256x32
tee -o area.rpt stat -liberty ss.lib
write_verilog -noattr -noexpr -nohex -simple-lhs mapped.v
YS
yosys -m slang -s synth.ys >synth.log 2>&1 || { tail -30 synth.log; exit 1; }
test -s mapped.v && tail -10 area.rpt
