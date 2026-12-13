from pathlib import Path
import sys
src=Path("rtl_v3/taalas_stories260k_top.sv").read_text()
functions=src[src.index("    function automatic logic signed [31:0] sat("):src.index("    function automatic logic signed [15:0] q8(")]
logic=src[src.index("    wire act_fire="):src.index("    // Each group stores")]
assert 'if (act_valid[1]) vec[act_dst1]<=activated_q;' in src
assert 'wire signed [63:0] act_product=64\'(swish_q)*64\'(up_q);' in src
Path(sys.argv[1]).write_text("""module check(input logic clk,rst_n,input logic signed [63:0] act_product);
localparam int ACT=1,FETCH=2,DOT=3;
logic [2:0] state=0;
logic [8:0] idx=0;
logic [3:0] beat=0;
"""+functions+logic+"""
logic [1:0] due=0;
logic [7:0] last0,last1;
logic signed [31:0] v0,v1;
logic boot=1;
always @(posedge clk) begin
    boot<=0;
    if(boot) assume(!rst_n);
    if(!rst_n)begin state<=0;idx<=0;due<=0;beat<=0;end
    else begin
        case(state)
        0: state<=ACT;
        ACT: if(idx==176) begin state<=FETCH;idx<=0;end else idx<=idx+1;
        FETCH: begin state<=DOT;beat<=0;end
        DOT: if(beat==10) state<=0; else beat<=beat+1;
        endcase
        due<={due[0],state==ACT && idx>=5};
        v0<=q16(act_product);v1<=v0;
        last0<=idx-5;last1<=last0;
        assert(act_valid[1]==due[1]);
        if(due[1]) begin
            assert(activated_q==v1 && act_dst1==last1 && act_dst1<172);
            if(state==DOT) assert(beat==0 && act_dst1==171);
            if(state==FETCH) assert(act_dst1==170);
            cover(state==DOT && act_dst1==171);
        end
    end
end
endmodule
""")
