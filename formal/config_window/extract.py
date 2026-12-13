"""Check the actual ingress, address mapping and row write enables."""
from pathlib import Path
import sys

rtl = (Path(__file__).resolve().parents[2]/"rtl_v3/taalas_stories260k_top.sv").read_text()


def segment(first,last):
    p=rtl.index(first)
    return rtl[p:rtl.index(last,p)]


parts = [
    segment('    logic [3:0] cfg_pipe;', '    assign in_ready_o='),
    segment('    wire config_ok', '    // Keep the matrix'),
    segment('    // Each down matrix','    wire restart='),
    '    for (genvar r=0;r<MAC_ROWS;r++) begin : rows\n',
    segment('        logic wr_q;', '        wire [127:0] low;')]
head = """
module check(input logic clk,rst_n,cfg_valid_i,input logic [15:0] cfg_addr_i,
             input logic [2:0] cfg_space_i,input logic [127:0] cfg_data_i);
    localparam int MAC_ROWS=4,HEAD_BITS=10,WA=12,IDLE=0,state=0;
    wire busy_o,cmd_ready_o,cfg_ready_o;
    logic init=1;
    logic [3:0] expect_w;
    logic [15:0] addr[4];
    logic [127:0] word[4];
    wire [3:0] writes;
"""
tail = """
        assign writes[r]=wr;
        always @(posedge clk) if(rst_n && !init && wr) begin
            assert(local_word==word[3]);
            assert({2'(r),local_addr}==oracle(addr[3]));
            assert(local_addr<4072);
        end
    end
    function automatic logic [13:0] oracle(input logic [15:0] a);
        int b,row;
        b=(a/2848)*2848+2144;
        row=(a-b)/11;
        if (a>=b && a<14240)
            oracle=14'((row%4)*4096+b/4+(row/4)*11+(a-b)%11);
        else oracle=14'(((a/4)%4)*4096+(a/16)*4+a%4);
    endfunction
    always @(posedge clk) begin
        if(init) assume(!rst_n);
        init<=0;
        if(!rst_n) expect_w<=0;
        else begin
            expect_w<={expect_w[2:0],cfg_valid_i && cfg_space_i==0 && cfg_addr_i<16288};
            addr[0]<=cfg_addr_i;word[0]<=cfg_data_i;
            for(int k=1;k<4;k++) begin addr[k]<=addr[k-1];word[k]<=word[k-1];end
            assert((writes & (writes-1))==0);
            assert((|writes)==expect_w[3]);
            if(|expect_w || cfg_valid_i) assert(!cmd_ready_o);
            cover(&expect_w && writes[3]);
            cover(writes[0] && addr[3]==2144);
        end
    end
endmodule
"""
Path(sys.argv[1]).write_text(head+''.join(parts)+tail)
