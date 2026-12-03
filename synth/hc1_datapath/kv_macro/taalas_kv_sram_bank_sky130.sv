// Raw HC1 KV bank bound to two single-port SKY130 SRAM22 words per depth
// slice. The lower 64 bits are data and the upper eight are SECDED.
module taalas_kv_sram_bank_sky130 #(
    parameter int ROWS = 1024,
    localparam int ROW_W = (ROWS > 1) ? $clog2(ROWS) : 1
) (
    input  logic             clk,
    input  logic             enable_i,
    input  logic             write_i,
    input  logic [ROW_W-1:0] row_i,
    input  logic [71:0]      data_i,
    output logic [71:0]      data_o
);
    localparam int MACRO_ADDR_W = 10;
    localparam int MACRO_ROWS = 1 << MACRO_ADDR_W;
    localparam int SLICES = (ROWS + MACRO_ROWS - 1) / MACRO_ROWS;
    localparam int SLICE_W = (SLICES > 1) ? $clog2(SLICES) : 1;

    logic [MACRO_ADDR_W-1:0] macro_addr;
    logic [SLICE_W-1:0] req_slice;
    logic [71:0] slice_data [SLICES];

    assign macro_addr = MACRO_ADDR_W'(row_i);
    assign req_slice = SLICE_W'(row_i >> MACRO_ADDR_W);

    for (genvar slice = 0; slice < SLICES; slice++) begin : gen_depth
        logic ce;
        assign ce = enable_i && (req_slice == SLICE_W'(slice));

        // The pair wrapper suppresses requests during reset. Retain stored
        // words across that reset, as in the logical raw-bank interface.
        sram22_1024x64m4w8 u_data (
            .clk(clk), .rstb(1'b1), .ce(ce), .we(write_i), .wmask(8'hff),
            .addr(macro_addr), .din(data_i[63:0]), .dout(slice_data[slice][63:0])
        );
        sram22_1024x8m8w1 u_ecc (
            .clk(clk), .rstb(1'b1), .ce(ce), .we(write_i), .wmask(8'hff),
            .addr(macro_addr), .din(data_i[71:64]), .dout(slice_data[slice][71:64])
        );
    end

    if (SLICES == 1) begin : gen_single_slice
        assign data_o = slice_data[0];
    end else begin : gen_cascade
        logic [SLICE_W-1:0] read_slice_q;

        // SRAM22 clocks the data output on this same edge. Only the slice
        // tag is registered, so the pair wrapper retains its original cadence.
        always_ff @(posedge clk)
            if (enable_i && !write_i)
                read_slice_q <= req_slice;

        assign data_o = slice_data[read_slice_q];
    end
endmodule
