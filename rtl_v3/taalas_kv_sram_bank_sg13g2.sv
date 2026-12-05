// IHP SG13G2 raw KV bank. Two 8192x32 data macros and one 4096x16
// ECC macro store 8192 complete 72-bit rows without width padding.
module taalas_kv_sram_bank_sg13g2 #(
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
    localparam int MACRO_ADDR_W = 13;
    localparam int MACRO_ROWS = 1 << MACRO_ADDR_W;
    localparam int SLICES = (ROWS + MACRO_ROWS - 1) / MACRO_ROWS;
    localparam int SLICE_W = (SLICES > 1) ? $clog2(SLICES) : 1;

    logic [MACRO_ADDR_W-1:0] macro_addr;
    logic [SLICE_W-1:0] req_slice;
    logic [SLICE_W-1:0] read_slice_q;
    logic ecc_half_q;
    logic [15:0] ecc_mask;
    logic [71:0] slice_data [SLICES];

    assign macro_addr = MACRO_ADDR_W'(row_i);
    assign req_slice = SLICE_W'(row_i >> MACRO_ADDR_W);
    assign ecc_mask = macro_addr[12] ? 16'hff00 : 16'h00ff;

    for (genvar slice = 0; slice < SLICES; slice++) begin : gen_depth
        logic ce;
        logic [63:0] data_word;
        logic [15:0] ecc_word;
        assign ce = enable_i && (req_slice == SLICE_W'(slice));

        for (genvar part = 0; part < 2; part++) begin : gen_data
            RM_IHPSG13_1P_8192x32_c4 u_macro (
                .A_CLK(clk), .A_MEN(ce), .A_WEN(write_i), .A_REN(!write_i),
                .A_ADDR(macro_addr), .A_DLY(1'b1),
                .A_DIN(data_i[32*part+:32]), .A_DOUT(data_word[32*part+:32])
            );
        end

        // Rows separated by 4096 share an ECC word. The high address bit
        // chooses a half and the per-bit mask preserves the other row.
        RM_IHPSG13_1P_4096x16_c3_bm_bist u_ecc (
            .A_CLK(clk), .A_MEN(ce), .A_WEN(write_i), .A_REN(!write_i),
            .A_ADDR(macro_addr[11:0]), .A_DLY(1'b1),
            .A_DIN({2{data_i[71:64]}}), .A_BM(ecc_mask), .A_DOUT(ecc_word),
            .A_BIST_CLK(1'b0), .A_BIST_EN(1'b0), .A_BIST_MEN(1'b0),
            .A_BIST_WEN(1'b0), .A_BIST_REN(1'b0), .A_BIST_ADDR(12'b0),
            .A_BIST_DIN(16'b0), .A_BIST_BM(16'b0)
        );

        assign slice_data[slice] = {ecc_half_q ? ecc_word[15:8] : ecc_word[7:0], data_word};
    end

    // The vendor macros register their read data on the request edge.
    // Register only the mux selections to preserve that latency.
    always_ff @(posedge clk) begin
        if (enable_i && !write_i) begin
            ecc_half_q <= macro_addr[12];
            read_slice_q <= req_slice;
        end
    end

    if (SLICES == 1) begin : gen_single_slice
        assign data_o = slice_data[0];
    end else begin : gen_cascade
        assign data_o = slice_data[read_slice_q];
    end
endmodule
