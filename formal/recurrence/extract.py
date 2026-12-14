"""Cut only the unchanged multipliers. All 16 leaves are arbitrary 48-bit words."""
from pathlib import Path
f=Path('rtl_v3/taalas_flash_decode_attention.sv').read_text()
m=Path('rtl_v3/taalas_stories_sram.sv').read_text()
assert f.count('finish_history(')==2 and 'combined=finish_history(s[9],c[9]);' in f
fun=f[f.index('    function automatic logic [63:0] finish_history'):f.index('    function automatic logic [48:0] rescaled_history')]
assert 'assign tree[16+i]=x*w;' in m
mac=m[m.index('    for (genvar i=8;i<16;i++) begin : groups'):].split('endmodule')[0]
print("""module arithmetic(input logic clk, enable, input logic [63:0] a,b,
                         input logic [15:0][47:0] words);
"""+fun+"""
    wire signed [47:0] tree[1:31];
    for (genvar i=0;i<16;i++) assign tree[16+i]=words[i];
    wire signed [47:0] partial_o;
"""+mac+"""
    logic [47:0] ref4[4];
    logic loaded=0,held=0;
    always @(posedge clk) begin
        assert(finish_history(a,b)==a+b);
        if(enable)begin
            loaded<=1;
            for(int i=0;i<4;i++)
                ref4[i]<= (words[4*i]+words[4*i+1])+(words[4*i+2]+words[4*i+3]);
        end
        if(loaded) begin
            assert(partial_o==((ref4[0]+ref4[1])+(ref4[2]+ref4[3])));
            if(!enable)held<=1;
        end
        cover(held && enable);
    end
endmodule""")
