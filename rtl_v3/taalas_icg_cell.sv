`timescale 1ns / 1ps
// =============================================================================
// Module:      taalas_icg_cell
// Description: Commercial Glitch-Free Integrated Clock Gating (ICG) Cell with
//              DFT Scan-Enable Override (`dft_scan_en_i`).
//              - Under `TAALAS_STORIES_SG13`: maps directly to the foundry IHP
//                SG13G2 standard-cell latch-based ICG `sg13g2_lgcp_1` (or
//                `sg13g2_slgcp_1` when `HAS_SCAN_PIN` is used).
//              - Under `TAALAS_STORIES_ASAP7`: maps directly to the open ASAP7
//                7nm FinFET RVT scan-aware latch-based ICG `ICGx2_ASAP7_75t_R`
//                with native `ENA` and `SE` ports.
//              - Portable RTL / Simulation / Formal: active-low transparent
//                enable latch feeding clock AND gate, preventing clock glitches.
// =============================================================================
module taalas_icg_cell (
    input  logic clk_i,
    input  logic en_i,
    input  logic dft_scan_en_i,
    output logic gclk_o
);
`ifdef TAALAS_STORIES_SG13
    wire eff_en = en_i | dft_scan_en_i;
    sg13g2_lgcp_1 u_sg13_icg (
        .CLK  (clk_i),
        .GATE (eff_en),
        .GCLK (gclk_o)
    );
`elsif TAALAS_STORIES_ASAP7
    ICGx2_ASAP7_75t_R u_asap7_icg (
        .CLK  (clk_i),
        .ENA  (en_i),
        .SE   (dft_scan_en_i),
        .GCLK (gclk_o)
    );
`else
    wire eff_en = en_i | dft_scan_en_i;
    logic en_latch_q;
    /* verilator lint_off LATCH */
    always_latch begin
        if (!clk_i) begin
            en_latch_q = eff_en;
        end
    end
    /* verilator lint_on LATCH */
    assign gclk_o = clk_i & en_latch_q;
`endif
endmodule
