"""Produce a specialized synthesis input. The equivalence reference stays untouched."""
from pathlib import Path
import re, os, sys
flow = Path(__file__).resolve().parent
rtl = (flow.parents[1] / "rtl_v3/taalas_sram_mbist_ctrl.sv").read_text()
interface = rtl[:rtl.index("    typedef enum")]
Path("candidate.sv").write_text(interface + (flow/"mb600_core.svh").read_text())
banned=' '.join('-dont_use '+typ+'x'+str(d)+'_ASAP7_75t_R' for typ in ['OR5','AND5','OR4','AND4','OR3','AND3'] for d in (1,2,4))
pdk=Path(os.environ['ASAP7'])
Path('map.ys').write_text(f"""read_verilog -sv candidate.sv
hierarchy -check -top taalas_sram_mbist_ctrl
synth -top taalas_sram_mbist_ctrl -flatten -noabc
dfflegalize -cell $_DFF_P_ 01 -cell $_DFF_N_ 01 -cell $_DFF_PN0_ 01 -cell $_DFF_PN1_ 01 -cell $_DFFSR_PNN_ 01
techmap -map {flow}/asap7_dff_techmap.v
opt_clean -purge
abc -D 360 -liberty {pdk}/lib/NLDM/asap7_rvt_ss_merged.lib -dont_use *x1p*_ASAP7* -dont_use *xp*_ASAP7* -dont_use SDF* -dont_use ICG* {banned}
opt_clean -purge
hilomap -singleton -hicell TIEHIx1_ASAP7_75t_R H -locell TIELOx1_ASAP7_75t_R L
setundef -zero
opt_clean -purge
stat
write_verilog -noattr -noexpr raw.v
""")
