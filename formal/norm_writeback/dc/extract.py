"""Use the top's actual arithmetic, valid chain and lane IDs. Cut at gamma SRAM output."""
from pathlib import Path
import sys
src=Path(sys.argv[1]).read_text()
f=src[src.index('    function automatic logic signed [31:0] sat('):src.index('    function automatic logic signed [15:0] q8(')]
logic=src[src.index('    logic signed [31:0] xi_q,gain_q;'):src.index('    wire signed [47:0] completed')]
assert 'if (norm_valid[2]) vec[norm_dst2]<=norm_wb_q;' in src
assert 'norm_part[k]<=weighted_q*' in logic
Path('norm.sv').write_text("""module norm(input logic clk,rst_n,
 input logic signed [31:0] xi,gain, input logic [47:0] reciprocal,
 input logic [8:0] idx, input logic [4:0] state,
 output logic valid, output logic [5:0] lane, output logic signed [31:0] value);
"""+src[src.index('    typedef enum logic [4:0]'):src.index('} state_t;')+10]+'\n'+f+logic+"""
assign valid=norm_valid[2];
assign lane=norm_dst2;
assign value=norm_wb_q;
endmodule
""")
