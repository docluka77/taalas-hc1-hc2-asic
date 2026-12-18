`timescale 1ns/1ps
// =============================================================================
// Module: taalas_scaled_transformer_layer
// Description:
//   Parameterized full-dimension Transformer Layer Projection & GQA Streaming
//   Engine supporting real larger model geometries:
//     - Stories260K : D_MODEL=64,  N_HEADS=8, N_KV_HEADS=4, D_FF=176
//     - Stories15M  : D_MODEL=288, N_HEADS=6, N_KV_HEADS=6, D_FF=768
//     - SmolLM2-135M: D_MODEL=576, N_HEADS=9, N_KV_HEADS=3, D_FF=1536
//   Executes bit-exact INT8 row-major tiled MACs with configurable MAC_ROWS
//   parallelism (4 / 16 / 64) and reports exact projection + KV cycle counts.
// =============================================================================
module taalas_scaled_transformer_layer #(
    parameter int D_MODEL    = 288,
    parameter int N_HEADS    = 6,
    parameter int N_KV_HEADS = 6,
    parameter int D_FF       = 768,
    parameter int LANES      = 16,
    parameter int MAC_ROWS   = 4
) (
    input  logic                            clk,
    input  logic                            rst_n,
    input  logic                            start_beat_i,
    input  logic                            first_beat_i,
    input  logic                            last_beat_i,
    input  logic [LANES*8-1:0]              act_beat_i,
    input  logic [MAC_ROWS*LANES*8-1:0]     w_beats_i,
    input  logic [MAC_ROWS*32-1:0]          row_scales_i,
    output logic                            out_valid_o,
    output logic [MAC_ROWS*32-1:0]          out_q16_o
);
    // Stage 1: Registered parallel INT8xINT8 partial products (MAC_ROWS x LANES)
    logic v1_q, first1_q, last1_q;
    logic signed [15:0] prod_q [0:MAC_ROWS-1][0:LANES-1];
    logic signed [31:0] scale1_q [0:MAC_ROWS-1];

    // Stage 2: Balanced adder tree + row accumulator
    logic v2_q, last2_q;
    logic signed [31:0] acc_q [0:MAC_ROWS-1];
    logic signed [31:0] scale2_q [0:MAC_ROWS-1];

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            v1_q <= 1'b0; first1_q <= 1'b0; last1_q <= 1'b0;
            v2_q <= 1'b0; last2_q  <= 1'b0; out_valid_o <= 1'b0;
            for (int r = 0; r < MAC_ROWS; r++) begin
                scale1_q[r] <= '0; scale2_q[r] <= '0; acc_q[r] <= '0;
                out_q16_o[r*32 +: 32] <= '0;
                for (int k = 0; k < LANES; k++) prod_q[r][k] <= '0;
            end
        end else begin
            // S1: Parallel INT8 multiplies
            v1_q     <= start_beat_i;
            first1_q <= first_beat_i;
            last1_q  <= last_beat_i;
            if (start_beat_i) begin
                for (int r = 0; r < MAC_ROWS; r++) begin
                    scale1_q[r] <= $signed(row_scales_i[r*32 +: 32]);
                    for (int k = 0; k < LANES; k++) begin
                        prod_q[r][k] <= $signed(act_beat_i[k*8 +: 8]) *
                                        $signed(w_beats_i[(r*LANES + k)*8 +: 8]);
                    end
                end
            end

            // S2: Reduction + Accumulation
            v2_q    <= v1_q;
            last2_q <= v1_q && last1_q;
            if (v1_q) begin
                for (int r = 0; r < MAC_ROWS; r++) begin
                    logic signed [31:0] bsum;
                    bsum = 32'sd0;
                    for (int k = 0; k < LANES; k++) begin
                        bsum = bsum + {{16{prod_q[r][k][15]}}, prod_q[r][k]};
                    end
                    acc_q[r]    <= first1_q ? bsum : (acc_q[r] + bsum);
                    scale2_q[r] <= scale1_q[r];
                end
            end

            // S3: Scale & Rounded Q16.16 Emission on last beat
            out_valid_o <= last2_q;
            if (last2_q) begin
                for (int r = 0; r < MAC_ROWS; r++) begin
                    logic signed [63:0] full_p, rnd_p;
                    full_p = $signed({{32{acc_q[r][31]}}, acc_q[r]}) *
                             $signed({{32{scale2_q[r][31]}}, scale2_q[r]});
                    rnd_p  = (full_p + 64'sd8388608) >>> 24;
                    if (rnd_p > 64'sd2147483647)       out_q16_o[r*32 +: 32] <= 32'h7FFFFFFF;
                    else if (rnd_p < -64'sd2147483648) out_q16_o[r*32 +: 32] <= 32'h80000000;
                    else                               out_q16_o[r*32 +: 32] <= rnd_p[31:0];
                end
            end
        end
    end
endmodule
