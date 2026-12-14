"""Exercise the actual signed history path and both production MAC widths."""
from pathlib import Path
f=Path('rtl_v3/taalas_flash_decode_attention.sv').read_text()
m=Path('rtl_v3/taalas_stories_sram.sv').read_text()
print(m[m.index('module taalas_stories_mac'):])
print("""module stress;
"""+f[f.index('    function automatic logic [23:0] booth_controls'):f.index('    logic [23:0] controls_q')]+"""
    logic clk=0,en,wide;
    logic signed [48:0] acc,got,expected;
    logic signed [15:0] v;
    logic [15:0] f;
    logic signed [65:0] product;
    logic [511:0] x;
    logic [127:0] low;
    logic [31:0] high;
    wire signed [47:0] y8,y10;
    logic signed [63:0] sum8,sum10;
    taalas_stories_mac #(.B(8)) m8(clk,en,x,low,high,1'b0,y8);
    taalas_stories_mac #(.B(10)) m10(clk,en,x,low,high,wide,y10);
    initial begin
        for(int i=0;i<65536;i++)for(int j=0;j<5;j++)begin
            f=i;
            case(j)
                0:begin acc=49'h1000000000000;v=-32768;end
                1:begin acc=49'h0ffffffffffff;v=32767;end
                2:begin acc=-1;v=-1;end
                3:begin acc=0;v=$urandom;end
                default:begin acc={$urandom,$urandom};v=$urandom;end
            endcase
            product=acc*$signed({1'b0,f});
            expected=((product+66'sd16384)>>>15)+(66'(v)<<<15);
            got=rescaled_history(acc,v,f[15],booth_controls(f));
            if($isunknown(got)||got!==expected)$fatal(1,"history %d %d %d got %d expected %d",acc,v,f,got,expected);
        end
        for(int i=0;i<8192;i++)begin
            en=(i%7!=3);wide=i[0];high=$urandom;
            if(en)begin sum8=0;sum10=0;end
            for(int k=0;k<16;k++)begin
                logic signed [31:0] value;
                logic signed [7:0] w8;
                logic signed [9:0] w10;
                value=$urandom;w8=$urandom;
                if(i<2)begin value=i ? 32'h80000000 : 32'h7fffffff;w8=i ? -128 : 127;high='1;end
                w10=w8;
                if(wide)w10=$signed({high[2*k+:2],w8});
                x[32*k+:32]=value;low[8*k+:8]=w8;
                if(en)begin sum8+=64'(value)*64'(w8);sum10+=64'(value)*64'(w10);end
            end
            #1;clk=1;#1;
            if($isunknown({y8,y10}) || y8!==sum8[47:0] || y10!==sum10[47:0])
                $fatal(1,"mac beat %0d",i);
            clk=0;
        end
        $display("HISTORY_MAC_PASS 327680 8192 8192");
        $finish;
    end
endmodule""")
