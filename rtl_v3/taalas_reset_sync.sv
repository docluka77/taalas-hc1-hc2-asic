`timescale 1ns / 1ps
// =============================================================================
// Module:      taalas_reset_sync
// Description: Production Async-Assert, Sync-Deassert 2-FF Reset Synchronizer
//              with DFT scan-mode bypass and glitch-free synchronous soft reset.
// =============================================================================
module taalas_reset_sync #(
    parameter int SYNC_STAGES = 2
) (
    input  logic clk_i,
    input  logic async_rst_n_i,
    input  logic soft_rst_i,
    input  logic dft_rst_bypass_i,
    output logic rst_n_o,
    output logic sync_rst_n_o
);
    (* ASYNC_REG = "TRUE" *) logic [SYNC_STAGES-1:0] rst_sync_q;
    logic soft_rst_n_q;

    always_ff @(posedge clk_i or negedge async_rst_n_i) begin
        if (!async_rst_n_i) begin
            rst_sync_q <= '0;
        end else begin
            rst_sync_q <= {rst_sync_q[SYNC_STAGES-2:0], 1'b1};
        end
    end

    wire hard_rst_n = dft_rst_bypass_i ? async_rst_n_i : rst_sync_q[SYNC_STAGES-1];
    assign rst_n_o  = hard_rst_n;

    always_ff @(posedge clk_i or negedge hard_rst_n) begin
        if (!hard_rst_n) begin
            soft_rst_n_q <= 1'b0;
        end else begin
            soft_rst_n_q <= !soft_rst_i;
        end
    end

    assign sync_rst_n_o = dft_rst_bypass_i ? async_rst_n_i : (hard_rst_n && soft_rst_n_q);
endmodule
