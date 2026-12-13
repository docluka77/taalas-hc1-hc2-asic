"""Bind the same accepted-beat contract to both RTL elaborations."""
from pathlib import Path
import sys
s=Path('rtl_v3/taalas_flash_decode_attention.sv').read_text()
part=s[s.index('    localparam int DOT_W'):s.index('    end else begin : gen_score_direct')]
assert part.count('FREE_RUN_SCORE')==2
open(sys.argv[1],'x').write("""module score #(parameter bit FREE_RUN_SCORE=0)(
    input logic clk,rst_n,kv_valid_i,kv_last_i,start_seq_i,log2e_scale_en_i,
    input logic [255:0] q_heads_i,
    input logic [127:0] k_shared_i,v_shared_i,
    input logic [15:0] scale_log2e_q8_8_i,
    output logic [217:0] observed);
    localparam int DATA_W=16, HEAD_DIM=8, GQA_RATIO=2;
    localparam bit PIPELINE_SCORE=1, ISOLATE_SCORE_INPUTS=1;
"""+part+"""
    end
    assign observed={score_start,score_valid,score_last,score_valid ?
        {score_scale_log2e,score_scale,score_value,dot[0],dot[1]} : 215'b0};
endmodule
module check(input logic clk,rst_n,kv_valid_i,kv_last_i,start_seq_i,log2e_scale_en_i,
    input logic [255:0] q_heads_i,
    input logic [127:0] k_shared_i,v_shared_i,
    input logic [15:0] scale_log2e_q8_8_i);
    wire [217:0] a,b;
    score #(.FREE_RUN_SCORE(0)) held(.observed(a),.*);
    score #(.FREE_RUN_SCORE(1)) stream(.observed(b),.*);
    logic init=1;
    always @(posedge clk) begin
        if(init) assume(!rst_n);
        init<=0;
        if(!init) assert(a==b);
        cover(!init && rst_n && b[216] && b[215] && !kv_valid_i);
        cover(!init && rst_n && b[216] && kv_valid_i);
    end
endmodule
""")
