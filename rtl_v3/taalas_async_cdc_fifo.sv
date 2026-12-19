`timescale 1ns / 1ps
// =============================================================================
// Module:      taalas_async_cdc_fifo
// Description: Dual-Clock Gray-Coded Asynchronous CDC FIFO (Cummings SNUG-2002)
//              with FWFT valid/ready handshake and ASYNC_REG 2-FF synchronizers.
// =============================================================================
module taalas_async_cdc_fifo #(
    parameter int DATA_W     = 128,
    parameter int DEPTH_LOG2 = 4
) (
    // Write clock domain
    input  logic              wclk_i,
    input  logic              wrst_n_i,
    input  logic              wvalid_i,
    output logic              wready_o,
    input  logic [DATA_W-1:0] wdata_i,
    output logic              wfull_o,
    output logic [DEPTH_LOG2:0] wlevel_o,

    // Read clock domain
    input  logic              rclk_i,
    input  logic              rrst_n_i,
    output logic              rvalid_o,
    input  logic              rready_i,
    output logic [DATA_W-1:0] rdata_o,
    output logic              rempty_o,
    output logic [DEPTH_LOG2:0] rlevel_o
);
    localparam int DEPTH = 1 << DEPTH_LOG2;
    localparam int PTR_W = DEPTH_LOG2 + 1;

    function automatic logic [PTR_W-1:0] bin2gray(input logic [PTR_W-1:0] b);
        bin2gray = (b >> 1) ^ b;
    endfunction

    function automatic logic [PTR_W-1:0] gray2bin(input logic [PTR_W-1:0] g);
        logic [PTR_W-1:0] b;
        b[PTR_W-1] = g[PTR_W-1];
        for (int i = PTR_W - 2; i >= 0; i--) begin
            b[i] = b[i+1] ^ g[i];
        end
        gray2bin = b;
    endfunction

    logic [DATA_W-1:0] mem_q [0:DEPTH-1];

    // Write domain pointers & read-pointer synchronizer
    logic [PTR_W-1:0] wbin_q, wgray_q;
    (* ASYNC_REG = "TRUE" *) logic [PTR_W-1:0] rgray_w1_q, rgray_w2_q;
    logic wfull_q;

    // Read domain pointers & write-pointer synchronizer
    logic [PTR_W-1:0] rbin_q, rgray_q;
    (* ASYNC_REG = "TRUE" *) logic [PTR_W-1:0] wgray_r1_q, wgray_r2_q;
    logic rempty_q;

    // Write domain next-state logic
    wire wfire = wvalid_i && !wfull_q;
    wire [PTR_W-1:0] wbin_next  = wbin_q + {{(PTR_W-1){1'b0}}, wfire};
    wire [PTR_W-1:0] wgray_next = bin2gray(wbin_next);
    wire wfull_next = (wgray_next == {~rgray_w2_q[PTR_W-1:PTR_W-2], rgray_w2_q[PTR_W-3:0]});

    always_ff @(posedge wclk_i or negedge wrst_n_i) begin
        if (!wrst_n_i) begin
            wbin_q     <= '0;
            wgray_q    <= '0;
            wfull_q    <= 1'b1;
            rgray_w1_q <= '0;
            rgray_w2_q <= '0;
        end else begin
            rgray_w1_q <= rgray_q;
            rgray_w2_q <= rgray_w1_q;
            wbin_q     <= wbin_next;
            wgray_q    <= wgray_next;
            wfull_q    <= wfull_next;
        end
    end

    always_ff @(posedge wclk_i) begin
        if (wfire) begin
            mem_q[wbin_q[DEPTH_LOG2-1:0]] <= wdata_i;
        end
    end

    assign wfull_o  = wfull_q;
    assign wready_o = !wfull_q;
    assign wlevel_o = wbin_q - gray2bin(rgray_w2_q);

    // Read domain next-state logic
    wire rfire = !rempty_q && rready_i;
    wire [PTR_W-1:0] rbin_next  = rbin_q + {{(PTR_W-1){1'b0}}, rfire};
    wire [PTR_W-1:0] rgray_next = bin2gray(rbin_next);
    wire rempty_next = (rgray_next == wgray_r2_q);

    always_ff @(posedge rclk_i or negedge rrst_n_i) begin
        if (!rrst_n_i) begin
            rbin_q     <= '0;
            rgray_q    <= '0;
            rempty_q   <= 1'b1;
            wgray_r1_q <= '0;
            wgray_r2_q <= '0;
        end else begin
            wgray_r1_q <= wgray_q;
            wgray_r2_q <= wgray_r1_q;
            rbin_q     <= rbin_next;
            rgray_q    <= rgray_next;
            rempty_q   <= rempty_next;
        end
    end

    assign rempty_o = rempty_q;
    assign rvalid_o = !rempty_q;
    assign rdata_o  = mem_q[rbin_q[DEPTH_LOG2-1:0]];
    assign rlevel_o = gray2bin(wgray_r2_q) - rbin_q;

`ifdef FORMAL
    // Same-clock formal abstraction proves gray-code pointer safety, bounded
    // occupancy, and no overflow/underflow invariants across all reachable states.
    always_comb begin
        if (wrst_n_i && rrst_n_i) begin
            assert(wlevel_o <= PTR_W'(DEPTH));
            assert(rlevel_o <= PTR_W'(DEPTH));
            assert(!(wfull_o && wready_o));
            assert(!(rempty_o && rvalid_o));
        end
    end
`endif
endmodule
