"""Extract the post-multiply pipeline. Products are unconstrained signed words."""
from pathlib import Path
import sys
s=Path('rtl_v3/taalas_stories260k_top.sv').read_text()
sat=s[s.index('    function automatic logic signed [31:0] sat('):s.index('    function automatic logic signed [31:0] q16(')]
p=s[s.index('    wire norm_fire='):s.index('    wire signed [47:0] completed')]
mul="weighted_q*$signed({1'b0,reciprocal[16*k+:16]})"
assert p.count(mul)==1 and 'logic signed [48:0] norm_part[3];' in p
assert 'if (norm_valid[2]) vec[norm_dst2]<=norm_wb_q;' in s
assert 'vec[idx-2]<=normalized;' not in s
p=p.replace(mul,'parts[k]')
Path(sys.argv[1]).write_text("""module check(input logic clk,rst_n, input logic signed [48:0] parts[3]);
localparam int NORM_APPLY=1,NORM_DRAIN=2,FETCH=3,DOT=4;
logic [2:0] state;
logic [8:0] idx;
logic [3:0] beat;
"""+sat+p+"""
wire signed [63:0] lo={{15{parts[0][48]}},parts[0]};
wire signed [63:0] mid={parts[1][47:0],16'b0};
wire signed [63:0] high={parts[2][31:0],32'b0};
wire signed [63:0] rounded=lo+mid+high+64'sd8388608;
logic boot=1;
logic [2:0] valid;
logic [31:0] expected[3];
logic [8:0] lane[3];
always @(posedge clk) begin
    if(boot) assume(!rst_n);
    boot<=0;
    if(!rst_n) begin
        valid<=0; idx<=0; state<=NORM_APPLY; beat<=0;
    end else begin
        case(state)
            NORM_APPLY,NORM_DRAIN: begin
                idx<=idx+1;
                if(idx==63) state<=NORM_DRAIN;
                if(idx==65) begin state<=FETCH;idx<=0;end
            end
            FETCH: state<=DOT;
            DOT: if(beat<3) beat<=beat+1;
        endcase
        valid<={valid[1:0],idx>=2 && idx<=65};
        lane[0]<=idx-2;
        expected[0]<=sat(rounded>>>24);
        for(int i=1;i<3;i++) begin
            expected[i]<=expected[i-1];
            lane[i]<=lane[i-1];
        end
        assert(norm_valid[2]==valid[2]);
        if(valid[2]) begin
            assert(norm_wb_q==expected[2]);
            assert({3'b0,norm_dst2}==lane[2]);
            if(state==FETCH) assert(norm_dst2==61);
            if(state==DOT) begin
                assert(beat<=1 && norm_dst2==62+beat);
                assert(norm_dst2>=16*(beat+1));
                cover(beat==1 && norm_dst2==63);
            end
        end
    end
end
endmodule
""")
