"""Check generation over full rotations and all data muxes under arbitrary masks."""
from pathlib import Path
s=Path('rtl_v3/taalas_stories260k_top.sv').read_text()
i=s.index('    logic [47:0] rot_we;')
j=s.index('    for (genvar j=0;j<32;j++) begin : write_query',i)
k=s.index('    // ACT issues',j)
assert 'wire rotating=state==ROTATE || (state==DRAIN && matrix==V);' in s
print("""module rotate(input logic clk,rst_n,start);
    logic [8:0] idx;
    logic rotating;
""" + s[i:j] + """
    logic boot=1,done;
    always @(posedge clk) begin
        if(boot)assume(!rst_n);
        boot<=0;
        if(!rst_n)begin
            rotating<=0;idx<=0;done<=0;
        end else begin
            if(!rotating)begin rotating<=start;idx<=0;end
            else if(idx==52)begin rotating<=0;idx<=0;done<=1;end
            else idx<=idx+1;
            if(rotating && idx>=5)assert(rot_we==(48'b1<<(idx-5)));
            else assert(rot_we==0);
            cover(rot_we[47]);
            cover(done && rotating && idx==6);
        end
    end
endmodule

module payload(input logic clk,input logic [47:0] rot_we,input logic [15:0] rot_a,rot_b);
    logic [1023:0] query;
    logic [511:0] key;
""" + s[j:k] + """
    wire [1535:0] data={key,query};
    logic boot=1;
    always @(posedge clk) begin
        boot<=0;
        cover(rot_we[32] && !rot_we[31]);
    end
    for(genvar j=0;j<48;j++)begin
        wire [31:0] word=data[32*j+:32];
        logic [31:0] held,d;
        logic we;
        always @(posedge clk) begin
            held<=word;
            d<={rot_b,rot_a};
            we<=rot_we[j];
            if(!boot)assert(word==(we ? d : held));
        end
    end
endmodule""")
