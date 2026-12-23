"""Check the specialized FSM against the unchanged parameterized RTL, all cycles."""
import re
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[2]
top = 'taalas_sram_mbist_ctrl'
ref = (root / ('rtl_v3/' + top + '.sv')).read_text()
impl = Path('candidate.sv').read_text()
# Strengthen the output equality property with an inductive state relation.
# These are additional conclusions. No state or data assumptions are added.
def instrument(hdl, name, expr):
    hdl = hdl.replace('module '+top, 'module '+name, 1)
    hdl = hdl.replace('\n);', ',\n    output wire [95:0] relation\n);', 1)
    return hdl.replace('endmodule', '    assign relation = '+expr+';\nendmodule')

gold = """{16'h1 << state_q, 4'h1 << bank_q, addr_q, last_addr_q, cb_q, addr_q[0], 1'b1,
        (state_q == 1) && (addr_q == last_addr_q),
        ((state_q==1)||(state_q==3)||(state_q==5)) ? {&addr_q[7:0],&addr_q[3:0]} : 2'b0,
        do_cmp && (addr_q == last_addr_q), do_cmp && (addr_q == 0),
        do_cmp ? cmp_stage : 3'b0, do_cmp ? cmp_exp : 16'h0, do_cmp ? (addr_q-12'd1) : 12'd0}"""
gate = """{phase, banks, addr, last, cb, parity, (|last), phase[1] && end_m0, (phase[1]||phase[3]||phase[5]) ? carry : 2'b0, compare && at_top, compare && at_zero,
        compare ? stage : 3'b0, compare ? exp_word : 16'h0, compare ? dec : 12'd0}"""
Path('relation.sv').write_text(instrument(ref,'gold',gold)+instrument(impl,'gate',gate))
Path('prove.ys').write_text("""read_verilog -formal -sv relation.sv
proc
opt_clean
miter -equiv -make_outputs -make_assert gold gate pair
prep -top pair -flatten
async2sync
opt_clean
sat -verify -dump_vcd proof_failure.vcd -prove-asserts -tempinduct -maxsteps 6 -seq 2 -set-at 1 in_rst_n_i 0 -show-ports
""")
with open('proof.log','w') as out:
    subprocess.run(['yosys','-s','prove.ys'],stdout=out,stderr=subprocess.STDOUT,check=True)
assert 'Induction step proven: SUCCESS' in Path('proof.log').read_text()
