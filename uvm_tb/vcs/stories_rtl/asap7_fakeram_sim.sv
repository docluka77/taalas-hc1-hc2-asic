// RTL simulation only. The ORFS 128-bit views are empty black boxes.
// Reuse the ORFS parameterized 1-port model, including X corruption.
// Compile alongside fakeram7_2048x39.v and fakeram7_256x32.v.
// Never substitute these wrappers for Liberty, LEF or a timing model.
module fakeram_2048x128 (
    output wire [127:0] rd_out,
    input wire [10:0] addr_in,
    input wire we_in,
    input wire [127:0] wd_in,
    input wire clk, ce_in
);
    fakeram7_2048x39 #(.BITS(128), .WORD_DEPTH(2048), .ADDR_WIDTH(11))
        ram (.clk(clk), .ce_in(ce_in), .we_in(we_in), .addr_in(addr_in),
             .wd_in(wd_in), .rd_out(rd_out));
endmodule

module fakeram_512x128 (
    output wire [127:0] rd_out,
    input wire [8:0] addr_in,
    input wire we_in,
    input wire [127:0] wd_in,
    input wire clk, ce_in
);
    fakeram7_2048x39 #(.BITS(128), .WORD_DEPTH(512), .ADDR_WIDTH(9))
        ram (.clk(clk), .ce_in(ce_in), .we_in(we_in), .addr_in(addr_in),
             .wd_in(wd_in), .rd_out(rd_out));
endmodule
