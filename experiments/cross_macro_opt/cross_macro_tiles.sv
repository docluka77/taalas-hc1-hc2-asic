`timescale 1ns/1ps
// =============================================================================
// Real 4-Macro IHP SG13G2 SRAM Cross-Macro Datapath & Clock-Tree Benchmark
//   Instantiates 4 real RM_IHPSG13_1P_4096x16_c3_bm_bist hard macros
//   (2 Weight SRAM banks + 1 Scale SRAM bank + 1 KV SRAM bank) in a 2x2
//   facing-channel corridor matching Stories260K.
//
//   1. cross_macro_base     : Direct unpipelined SRAM->MAC->Scale->KV path
//   2. cross_macro_pipe_opt : Registered SRAM-output boundary + 2-stage MAC/Scale
//                             (bit-exact equivalent, +2 cycles latency)
// =============================================================================

module cross_macro_base (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               en_i,
    input  logic               we_i,
    input  logic [1:0]         wr_bank_i,
    input  logic [11:0]        addr_i,
    input  logic [15:0]        wdata_i,
    input  logic [31:0]        act_vec_i,
    output logic               valid_o,
    output logic signed [31:0] out_o
);
    wire [15:0] w0_dout, w1_dout, s_dout, kv_dout;
    wire we0 = en_i && we_i && (wr_bank_i == 2'd0);
    wire we1 = en_i && we_i && (wr_bank_i == 2'd1);
    wire we2 = en_i && we_i && (wr_bank_i == 2'd2);
    wire we3 = en_i && we_i && (wr_bank_i == 2'd3);
    wire rd  = en_i && !we_i;

    RM_IHPSG13_1P_4096x16_c3_bm_bist u_wbank0 (
        .A_CLK(clk), .A_MEN(rd || we0), .A_WEN(we0), .A_REN(rd), .A_DLY(1'b1),
        .A_ADDR(addr_i), .A_DIN(wdata_i), .A_DOUT(w0_dout),
        .A_BM(16'hFFFF), .A_BIST_CLK(1'b0), .A_BIST_EN(1'b0), .A_BIST_MEN(1'b0),
        .A_BIST_WEN(1'b0), .A_BIST_REN(1'b0), .A_BIST_ADDR(12'b0), .A_BIST_DIN(16'b0), .A_BIST_BM(16'b0)
    );
    RM_IHPSG13_1P_4096x16_c3_bm_bist u_wbank1 (
        .A_CLK(clk), .A_MEN(rd || we1), .A_WEN(we1), .A_REN(rd), .A_DLY(1'b1),
        .A_ADDR(addr_i), .A_DIN(wdata_i), .A_DOUT(w1_dout),
        .A_BM(16'hFFFF), .A_BIST_CLK(1'b0), .A_BIST_EN(1'b0), .A_BIST_MEN(1'b0),
        .A_BIST_WEN(1'b0), .A_BIST_REN(1'b0), .A_BIST_ADDR(12'b0), .A_BIST_DIN(16'b0), .A_BIST_BM(16'b0)
    );
    RM_IHPSG13_1P_4096x16_c3_bm_bist u_sbank (
        .A_CLK(clk), .A_MEN(rd || we2), .A_WEN(we2), .A_REN(rd), .A_DLY(1'b1),
        .A_ADDR(addr_i), .A_DIN(wdata_i), .A_DOUT(s_dout),
        .A_BM(16'hFFFF), .A_BIST_CLK(1'b0), .A_BIST_EN(1'b0), .A_BIST_MEN(1'b0),
        .A_BIST_WEN(1'b0), .A_BIST_REN(1'b0), .A_BIST_ADDR(12'b0), .A_BIST_DIN(16'b0), .A_BIST_BM(16'b0)
    );
    RM_IHPSG13_1P_4096x16_c3_bm_bist u_kvbank (
        .A_CLK(clk), .A_MEN(rd || we3), .A_WEN(we3), .A_REN(rd), .A_DLY(1'b1),
        .A_ADDR(addr_i), .A_DIN(wdata_i), .A_DOUT(kv_dout),
        .A_BM(16'hFFFF), .A_BIST_CLK(1'b0), .A_BIST_EN(1'b0), .A_BIST_MEN(1'b0),
        .A_BIST_WEN(1'b0), .A_BIST_REN(1'b0), .A_BIST_ADDR(12'b0), .A_BIST_DIN(16'b0), .A_BIST_BM(16'b0)
    );

    logic [31:0] act_q;
    logic        v1_q;

    // Unpipelined cross-macro combinational cone: SRAM A_DOUT -> 4-lane INT8 MAC -> 18x16 Scale -> KV residual
    logic signed [17:0] dot_comb;
    logic signed [33:0] scaled_comb;
    logic signed [31:0] res_comb;

    always_comb begin
        logic signed [15:0] p0, p1, p2, p3;
        p0 = $signed(act_q[ 7: 0]) * $signed(w0_dout[ 7: 0]);
        p1 = $signed(act_q[15: 8]) * $signed(w0_dout[15: 8]);
        p2 = $signed(act_q[23:16]) * $signed(w1_dout[ 7: 0]);
        p3 = $signed(act_q[31:24]) * $signed(w1_dout[15: 8]);
        dot_comb    = ({{2{p0[15]}}, p0} + {{2{p1[15]}}, p1}) + ({{2{p2[15]}}, p2} + {{2{p3[15]}}, p3});
        scaled_comb = dot_comb * $signed(s_dout);
        res_comb    = 32'((scaled_comb + 34'sd128) >>> 8) + {{16{kv_dout[15]}}, kv_dout};
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            v1_q <= 1'b0; act_q <= '0; valid_o <= 1'b0; out_o <= '0;
        end else begin
            v1_q <= rd;
            if (rd) act_q <= act_vec_i;
            valid_o <= v1_q;
            if (v1_q) out_o <= res_comb;
        end
    end
endmodule


module cross_macro_pipe_opt (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               en_i,
    input  logic               we_i,
    input  logic [1:0]         wr_bank_i,
    input  logic [11:0]        addr_i,
    input  logic [15:0]        wdata_i,
    input  logic [31:0]        act_vec_i,
    output logic               valid_o,
    output logic signed [31:0] out_o
);
    wire [15:0] w0_dout, w1_dout, s_dout, kv_dout;
    wire we0 = en_i && we_i && (wr_bank_i == 2'd0);
    wire we1 = en_i && we_i && (wr_bank_i == 2'd1);
    wire we2 = en_i && we_i && (wr_bank_i == 2'd2);
    wire we3 = en_i && we_i && (wr_bank_i == 2'd3);
    wire rd  = en_i && !we_i;

    RM_IHPSG13_1P_4096x16_c3_bm_bist u_wbank0 (
        .A_CLK(clk), .A_MEN(rd || we0), .A_WEN(we0), .A_REN(rd), .A_DLY(1'b1),
        .A_ADDR(addr_i), .A_DIN(wdata_i), .A_DOUT(w0_dout),
        .A_BM(16'hFFFF), .A_BIST_CLK(1'b0), .A_BIST_EN(1'b0), .A_BIST_MEN(1'b0),
        .A_BIST_WEN(1'b0), .A_BIST_REN(1'b0), .A_BIST_ADDR(12'b0), .A_BIST_DIN(16'b0), .A_BIST_BM(16'b0)
    );
    RM_IHPSG13_1P_4096x16_c3_bm_bist u_wbank1 (
        .A_CLK(clk), .A_MEN(rd || we1), .A_WEN(we1), .A_REN(rd), .A_DLY(1'b1),
        .A_ADDR(addr_i), .A_DIN(wdata_i), .A_DOUT(w1_dout),
        .A_BM(16'hFFFF), .A_BIST_CLK(1'b0), .A_BIST_EN(1'b0), .A_BIST_MEN(1'b0),
        .A_BIST_WEN(1'b0), .A_BIST_REN(1'b0), .A_BIST_ADDR(12'b0), .A_BIST_DIN(16'b0), .A_BIST_BM(16'b0)
    );
    RM_IHPSG13_1P_4096x16_c3_bm_bist u_sbank (
        .A_CLK(clk), .A_MEN(rd || we2), .A_WEN(we2), .A_REN(rd), .A_DLY(1'b1),
        .A_ADDR(addr_i), .A_DIN(wdata_i), .A_DOUT(s_dout),
        .A_BM(16'hFFFF), .A_BIST_CLK(1'b0), .A_BIST_EN(1'b0), .A_BIST_MEN(1'b0),
        .A_BIST_WEN(1'b0), .A_BIST_REN(1'b0), .A_BIST_ADDR(12'b0), .A_BIST_DIN(16'b0), .A_BIST_BM(16'b0)
    );
    RM_IHPSG13_1P_4096x16_c3_bm_bist u_kvbank (
        .A_CLK(clk), .A_MEN(rd || we3), .A_WEN(we3), .A_REN(rd), .A_DLY(1'b1),
        .A_ADDR(addr_i), .A_DIN(wdata_i), .A_DOUT(kv_dout),
        .A_BM(16'hFFFF), .A_BIST_CLK(1'b0), .A_BIST_EN(1'b0), .A_BIST_MEN(1'b0),
        .A_BIST_WEN(1'b0), .A_BIST_REN(1'b0), .A_BIST_ADDR(12'b0), .A_BIST_DIN(16'b0), .A_BIST_BM(16'b0)
    );

    // Stage 1: Cross-macro SRAM-output boundary registers (decouples SRAM T_access + macro flight from MAC!)
    logic [31:0]        act1_q, act2_q;
    logic [15:0]        w0_q, w1_q, s1_q, kv1_q;
    logic [15:0]        s2_q, kv2_q;
    logic signed [17:0] dot_q;
    logic               v1_q, v2_q, v3_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            v1_q <= 1'b0; v2_q <= 1'b0; v3_q <= 1'b0; valid_o <= 1'b0;
            act1_q <= '0; act2_q <= '0; w0_q <= '0; w1_q <= '0;
            s1_q <= '0; kv1_q <= '0; s2_q <= '0; kv2_q <= '0;
            dot_q <= '0; out_o <= '0;
        end else begin
            v1_q <= rd;
            if (rd) act1_q <= act_vec_i;

            // Boundary register capture right outside SRAM outputs
            v2_q <= v1_q;
            if (v1_q) begin
                act2_q <= act1_q;
                w0_q   <= w0_dout;
                w1_q   <= w1_dout;
                s1_q   <= s_dout;
                kv1_q  <= kv_dout;
            end

            // Stage 2: 4-lane INT8 balanced MAC
            v3_q <= v2_q;
            if (v2_q) begin
                logic signed [15:0] p0, p1, p2, p3;
                p0 = $signed(act2_q[ 7: 0]) * $signed(w0_q[ 7: 0]);
                p1 = $signed(act2_q[15: 8]) * $signed(w0_q[15: 8]);
                p2 = $signed(act2_q[23:16]) * $signed(w1_q[ 7: 0]);
                p3 = $signed(act2_q[31:24]) * $signed(w1_q[15: 8]);
                dot_q <= ({{2{p0[15]}}, p0} + {{2{p1[15]}}, p1}) + ({{2{p2[15]}}, p2} + {{2{p3[15]}}, p3});
                s2_q  <= s1_q;
                kv2_q <= kv1_q;
            end

            // Stage 3: Scale dequantize + KV residual add
            valid_o <= v3_q;
            if (v3_q) begin
                logic signed [33:0] sc;
                sc = dot_q * $signed(s2_q);
                out_o <= 32'((sc + 34'sd128) >>> 8) + {{16{kv2_q[15]}}, kv2_q};
            end
        end
    end
endmodule
