// Single-port, one-edge read. The portable backend deliberately has the same
// latency. Consumers use dout only on a qualified response. No array reset.
module taalas_stories_sram #(
    parameter int DEPTH=4096, WIDTH=32,
    localparam int AW=$clog2(DEPTH)
) (
    input logic clk,en,we,
    input logic [AW-1:0] addr,
    input logic [WIDTH-1:0] din,
    output logic [WIDTH-1:0] dout
);
`ifdef TAALAS_STORIES_SG13
    // Use the two families with complete slow/typical/fast views.
    localparam int MW=DEPTH<=4096 ? 16 : 32;
    localparam int MA=MW==16 ? 12 : 13;
    localparam int NW=(WIDTH+MW-1)/MW, ND=(DEPTH+(1<<MA)-1)>>MA;
    localparam int SW=ND==1 ? 1 : $clog2(ND);
    wire [SW-1:0] slice=SW'(addr>>MA);
    wire [NW*MW-1:0] padded=(NW*MW)'(din);
    wire [NW*MW-1:0] data[ND];
    logic [SW-1:0] selected;
    always_ff @(posedge clk) if (en && !we) selected<=slice;
    assign dout=WIDTH'(data[ND==1 ? 0 : selected]);
    for (genvar d=0;d<ND;d++) begin : depth
        wire ce=en && slice==SW'(d);
        for (genvar w=0;w<NW;w++) begin : width_bank
            if (MW==32) begin : wide
                RM_IHPSG13_1P_8192x32_c4 ram(
                    .A_CLK(clk),.A_MEN(ce),.A_WEN(we),.A_REN(!we),.A_DLY(1'b1),
                    .A_ADDR(13'(addr)),.A_DIN(padded[w*MW+:MW]),.A_DOUT(data[d][w*MW+:MW]));
            end else begin : narrow
                RM_IHPSG13_1P_4096x16_c3_bm_bist ram(
                    .A_CLK(clk),.A_MEN(ce),.A_WEN(we),.A_REN(!we),.A_DLY(1'b1),
                    .A_ADDR(12'(addr)),.A_DIN(padded[w*MW+:MW]),.A_DOUT(data[d][w*MW+:MW]),
                    .A_BM(16'hffff),.A_BIST_CLK(1'b0),.A_BIST_EN(1'b0),.A_BIST_MEN(1'b0),
                    .A_BIST_WEN(1'b0),.A_BIST_REN(1'b0),.A_BIST_ADDR(12'b0),
                    .A_BIST_DIN(16'b0),.A_BIST_BM(16'b0));
            end
        end
    end
`elsif TAALAS_STORIES_ASAP7
    // Official OpenROAD ASAP7 7nm FakeRAM macro mapping (fakeram_2048x128,
    // fakeram_512x128, fakeram7_2048x39, fakeram7_256x32) preserving exact
    // 1-cycle synchronous read latency and zero width-folding RMW hazards.
    localparam bit USE_SMALL32 = (DEPTH <= 512) && (WIDTH <= 32);
    localparam bit USE_NARROW39 = (!USE_SMALL32) && (WIDTH <= 39);
    localparam int MW = USE_SMALL32 ? 32 : (USE_NARROW39 ? 39 : 128);
    localparam int MA = USE_SMALL32 ? 8  : 11;
    localparam int NW = (WIDTH + MW - 1) / MW;
    localparam int ND = (DEPTH + (1 << MA) - 1) >> MA;
    localparam int SW = ND == 1 ? 1 : $clog2(ND);
    wire [SW-1:0] slice = (ND == 1) ? 1'b0 : SW'(addr >> MA);
    wire [NW*MW-1:0] padded = (NW*MW)'(din);
    wire [NW*MW-1:0] data[ND];
    logic [SW-1:0] selected;
    always_ff @(posedge clk) if (en && !we) selected <= slice;
    assign dout = WIDTH'(data[ND == 1 ? 0 : selected]);
    for (genvar d = 0; d < ND; d++) begin : depth
        localparam int REM = DEPTH - (d << MA);
        wire ce = en && (ND == 1 ? 1'b1 : (slice == SW'(d)));
        for (genvar w = 0; w < NW; w++) begin : width_bank
            if (USE_SMALL32) begin : ram_256x32
                fakeram7_256x32 ram (
                    .clk(clk), .ce_in(ce), .we_in(we),
                    .addr_in(8'(addr)), .wd_in(padded[w*MW +: MW]),
                    .rd_out(data[d][w*MW +: MW])
                );
            end else if (USE_NARROW39) begin : ram_2048x39
                fakeram7_2048x39 ram (
                    .clk(clk), .ce_in(ce), .we_in(we),
                    .addr_in(11'(addr)), .wd_in(padded[w*MW +: MW]),
                    .rd_out(data[d][w*MW +: MW])
                );
            end else if (REM <= 512) begin : ram_512x128
                fakeram_512x128 ram (
                    .clk(clk), .ce_in(ce), .we_in(we),
                    .addr_in(9'(addr)), .wd_in(padded[w*MW +: MW]),
                    .rd_out(data[d][w*MW +: MW])
                );
            end else begin : ram_2048x128
                fakeram_2048x128 ram (
                    .clk(clk), .ce_in(ce), .we_in(we),
                    .addr_in(11'(addr)), .wd_in(padded[w*MW +: MW]),
                    .rd_out(data[d][w*MW +: MW])
                );
            end
        end
    end
`else
    logic [WIDTH-1:0] mem[0:DEPTH-1];
    always_ff @(posedge clk) if (en) begin
        if (we) mem[addr]<=din;
        else dout<=mem[addr];
    end
`endif
endmodule

// A 16-lane dot beat. Explicit signed 32 x B products and a balanced sum.
// Signed 48 bits cover both supported row bounds for full-scale int32 x.
// Down has at most 176 INT8 products. Only the 64-term head can use INT10.
// A hypothetical 176-term INT10 row would need a wider accumulator.
module taalas_stories_mac #(parameter int B=8)(
    input logic clk,enable,
    input logic [511:0] vector_i,
    input logic [127:0] low_i,
    input logic [31:0] high_i,
    input logic wide_i,
    output logic signed [47:0] partial_o
);
    wire signed [47:0] tree[1:31];
    for (genvar i=0;i<16;i++) begin : product
        wire signed [7:0] lo=low_i[8*i+:8];
        wire signed [B-1:0] w=wide_i ? B'({high_i[2*i+:2],lo}) : B'($signed(lo));
        wire signed [31:0] x=vector_i[32*i+:32];
        assign tree[16+i]=x*w;
    end
    // Register adjacent pairs on the original beat enable. The three
    // remaining reduction levels feed the existing row accumulator.
    for (genvar i=8;i<16;i++) begin : groups
        logic signed [47:0] group_q;
        always_ff @(posedge clk) if (enable) group_q<=tree[2*i]+tree[2*i+1];
        assign tree[i]=group_q;
    end
    for (genvar i=1;i<8;i++) assign tree[i]=tree[2*i]+tree[2*i+1];
    assign partial_o=tree[1];
endmodule
