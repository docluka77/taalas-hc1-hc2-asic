`timescale 1ns / 1ps
/* verilator lint_off UNUSED */
/* verilator lint_off PINMISSING */
/* verilator lint_off PINCONNECTEMPTY */
// =============================================================================
// Module:      taalas_flash_decode_attention (M9 - Stage 12 rtl_v3 Optimized)
// Project:     Taalas HC1/HC2 Hardwired LLM Inference ASIC
// Description: Streaming base-2 softmax over Q8.8 queries, keys and values.
// Retains Q15 guard bits in the numerator through final normalization.
// =============================================================================

module taalas_flash_decode_attention #(
    parameter int HEAD_DIM  = 16,
    parameter int GQA_RATIO = 4,
    parameter int DATA_W    = 16
) (
    input  logic                                    clk,
    input  logic                                    rst_n,

    // Sequence Control Strobes
    input  logic                                    start_seq_i,
    input  logic                                    kv_valid_i,
    input  logic                                    kv_last_i,

    // GQA 4:1 Query Heads & Shared Broadcast Key/Value Vectors (Q8.8 Signed)
    input  logic [GQA_RATIO*HEAD_DIM*DATA_W-1:0]    q_heads_i,
    input  logic [HEAD_DIM*DATA_W-1:0]              k_shared_i,
    input  logic [HEAD_DIM*DATA_W-1:0]              v_shared_i,
    input  logic [15:0]                             scale_log2e_q8_8_i,
    input  logic                                    log2e_scale_en_i,

    // Streaming & Final Normalized Outputs
    output logic                                    step_valid_o,
    output logic                                    out_valid_o,
    output logic [GQA_RATIO*HEAD_DIM*DATA_W-1:0]    attn_out_o,
    output logic [GQA_RATIO*16-1:0]                 max_score_o,
    output logic [GQA_RATIO*24-1:0]                 denom_sum_o
);

    // -------------------------------------------------------------------------
    // Helper 1: Base-2 16-Segment Piecewise-Linear Exponential (exp2_pwl_q15)
    // Input x_q8_8 <= 0 in signed Q8.8. Returns 2^(x_q8_8 / 256) in unsigned
    // Q1.15 ([0..32768], where 32768 = 1.000000).
    // -------------------------------------------------------------------------
    function automatic logic [15:0] exp2_pwl_q15(input logic signed [16:0] x_q8_8);
        logic signed [8:0] int_floor;
        logic [7:0]        frac_u8;
        logic [3:0]        seg;
        logic [3:0]        delta;
        logic [15:0]       base_q15;
        logic [7:0]        slope_u8;
        logic [16:0]       mant_q15;
        logic [3:0]        rshift;
        begin
            if (x_q8_8 >= 17'sd0) begin
                exp2_pwl_q15 = 16'd32768;
            end else if (x_q8_8 < -17'sd3840) begin
                exp2_pwl_q15 = 16'd0;
            end else begin
                int_floor = 9'(x_q8_8 >>> 8);
                frac_u8   = x_q8_8[7:0];
                seg       = frac_u8[7:4];
                delta     = frac_u8[3:0];
                unique case (seg)
                    4'd0:  begin base_q15 = 16'd32768; slope_u8 = 8'd91;  end
                    4'd1:  begin base_q15 = 16'd34219; slope_u8 = 8'd95;  end
                    4'd2:  begin base_q15 = 16'd35734; slope_u8 = 8'd99;  end
                    4'd3:  begin base_q15 = 16'd37316; slope_u8 = 8'd103; end
                    4'd4:  begin base_q15 = 16'd38968; slope_u8 = 8'd108; end
                    4'd5:  begin base_q15 = 16'd40693; slope_u8 = 8'd113; end
                    4'd6:  begin base_q15 = 16'd42495; slope_u8 = 8'd118; end
                    4'd7:  begin base_q15 = 16'd44376; slope_u8 = 8'd123; end
                    4'd8:  begin base_q15 = 16'd46341; slope_u8 = 8'd128; end
                    4'd9:  begin base_q15 = 16'd48393; slope_u8 = 8'd134; end
                    4'd10: begin base_q15 = 16'd50535; slope_u8 = 8'd140; end
                    4'd11: begin base_q15 = 16'd52773; slope_u8 = 8'd146; end
                    4'd12: begin base_q15 = 16'd55109; slope_u8 = 8'd152; end
                    4'd13: begin base_q15 = 16'd57549; slope_u8 = 8'd159; end
                    4'd14: begin base_q15 = 16'd60097; slope_u8 = 8'd166; end
                    default: begin base_q15 = 16'd62757; slope_u8 = 8'd173; end
                endcase
                mant_q15 = 17'(base_q15) + 17'(12'(slope_u8) * 12'(delta));
                rshift   = 4'(-int_floor);
                exp2_pwl_q15 = 16'(mant_q15 >> rshift);
            end
        end
    endfunction
    // -------------------------------------------------------------------------
    // Apply the configurable Q8.8 scale before rounding the full dot product.
    localparam int DOT_W = 2*DATA_W + $clog2(HEAD_DIM);
    localparam int SCORE_W = DOT_W+1;
    logic signed [SCORE_W-1:0] score_s1_d [0:GQA_RATIO-1];
    always_comb begin
        for (int h=0; h<GQA_RATIO; h++) begin
            logic signed [DOT_W-1:0] dot;
            logic signed [15:0] q_word, k_word;
            logic signed [16:0] scale;
            logic signed [DOT_W+26:0] scaled;
            dot = '0;
            for (int d=0; d<HEAD_DIM; d++) begin
                q_word = kv_valid_i ? $signed(q_heads_i[(h*HEAD_DIM+d)*DATA_W+:DATA_W]) : '0;
                k_word = kv_valid_i ? $signed(k_shared_i[d*DATA_W+:DATA_W]) : '0;
                dot = dot + q_word*k_word;
            end
            scale = $signed({1'b0, scale_log2e_q8_8_i == 0 ? 16'd46 : scale_log2e_q8_8_i});
            scaled = dot * scale;
            if (log2e_scale_en_i) scaled = (scaled * 10'sd369) >>> 24;
            else scaled = scaled >>> 16;
            score_s1_d[h] = scaled[SCORE_W-1:0];
        end
    end
    logic               valid_s1_q;
    logic               last_s1_q;
    logic               first_tok_s1_q;
    logic               seq_active_q;
    logic signed [SCORE_W-1:0] score_s1_q [0:GQA_RATIO-1];
    logic signed [15:0] v_vec_s1_q [0:HEAD_DIM-1];

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_s1_q     <= 1'b0;
            last_s1_q      <= 1'b0;
            first_tok_s1_q <= 1'b0;
            seq_active_q   <= 1'b0;
            for (int h = 0; h < GQA_RATIO; h++) begin
                score_s1_q[h] <= -16'sd32767;
            end
            for (int d = 0; d < HEAD_DIM; d++) begin
                v_vec_s1_q[d] <= 16'sd0;
            end
        end else begin
            valid_s1_q <= kv_valid_i;
            last_s1_q  <= kv_valid_i && kv_last_i;
            if (start_seq_i && !kv_valid_i) begin
                seq_active_q <= 1'b0;
            end else if (kv_valid_i) begin
                first_tok_s1_q <= start_seq_i || (!seq_active_q);
                seq_active_q   <= kv_last_i ? 1'b0 : 1'b1;
                for (int h = 0; h < GQA_RATIO; h++) begin
                    score_s1_q[h] <= score_s1_d[h];
                end
                for (int d = 0; d < HEAD_DIM; d++) begin
                    v_vec_s1_q[d] <= $signed(v_shared_i[d*DATA_W +: DATA_W]);
                end
            end
        end
    end

    // =========================================================================
    // 33 denominator bits cover 131072 equally weighted Q15 tokens. The
    // accumulator also carries the signed 16-bit value (including -32768).
    logic valid_s2_q, last_s2_q;
    logic signed [15:0] attn_out_q [GQA_RATIO][HEAD_DIM];
    logic signed [SCORE_W-1:0] run_max_q [GQA_RATIO], prev_max_q [GQA_RATIO], next_max_d [GQA_RATIO];
    logic [32:0] run_denom_q [GQA_RATIO], next_denom_d [GQA_RATIO];
    logic signed [48:0] run_acc_q [GQA_RATIO][HEAD_DIM], next_acc_d [GQA_RATIO][HEAD_DIM];

    always_comb begin
        for (int h=0; h<GQA_RATIO; h++) begin
            logic signed [SCORE_W:0] old_score, new_score, maximum, old_delta, new_delta;
            logic [15:0] alpha, beta;
            logic [49:0] den_prod;
            old_score = run_max_q[h];
            new_score = score_s1_q[h];
            maximum = (first_tok_s1_q || new_score > old_score) ? new_score : old_score;
            next_max_d[h] = maximum[SCORE_W-1:0];
            old_delta = old_score-maximum;
            new_delta = new_score-maximum;
            alpha = first_tok_s1_q || old_delta < -3840 ? 16'd0 : exp2_pwl_q15(old_delta[16:0]);
            beta = new_delta < -3840 ? 16'd0 : exp2_pwl_q15(new_delta[16:0]);
            den_prod = run_denom_q[h]*alpha + 50'd16384;
            next_denom_d[h] = (den_prod >> 15) + beta;
            for (int d=0; d<HEAD_DIM; d++) begin
                logic signed [65:0] prior;
                logic signed [32:0] weighted;
                prior = run_acc_q[h][d] * $signed({1'b0,alpha}) + 66'sd16384;
                weighted = v_vec_s1_q[d] * $signed({1'b0,beta});
                next_acc_d[h][d] = (prior >>> 15) + weighted;
            end
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_s2_q  <= 1'b0;
            last_s2_q   <= 1'b0;
            for (int h = 0; h < GQA_RATIO; h++) begin
                run_max_q[h]   <= -16'sd32767;
                prev_max_q[h]  <= -16'sd32767;
                run_denom_q[h] <= 24'd32768;
                for (int d = 0; d < HEAD_DIM; d++) begin
                    run_acc_q[h][d]  <= 16'sd0;
                end
            end
        end else begin
            valid_s2_q  <= valid_s1_q;
            last_s2_q   <= valid_s1_q && last_s1_q;

            if (start_seq_i && !kv_valid_i && !valid_s1_q) begin
                for (int h = 0; h < GQA_RATIO; h++) begin
                    run_max_q[h]   <= -16'sd32767;
                    prev_max_q[h]  <= -16'sd32767;
                    run_denom_q[h] <= 24'd32768;
                    for (int d = 0; d < HEAD_DIM; d++) begin
                        run_acc_q[h][d] <= 16'sd0;
                    end
                end
            end else if (valid_s1_q) begin
                for (int h = 0; h < GQA_RATIO; h++) begin
                    prev_max_q[h]  <= first_tok_s1_q ? next_max_d[h] : run_max_q[h];
                    run_max_q[h]   <= next_max_d[h];
                    run_denom_q[h] <= next_denom_d[h];
                    for (int d = 0; d < HEAD_DIM; d++) begin
                        run_acc_q[h][d] <= next_acc_d[h][d];
                    end
                end
            end
        end
    end

    // For D > 0 the signed result is sat16(floor((A + floor(D/2))/D)).
    // Offset the quotient by 32768 so all 16 decisions are unsigned. Clamp
    // negative dividends to zero. A greedy 16-bit quotient saturates at
    // 65535 even when the dividend exceeds that representable range.
    // Flipping the sign bit then restores two's complement, including ties
    // toward +infinity for negative values.
    localparam int BITS_PER_STAGE = 2;
    localparam int DIV_STAGES = 16 / BITS_PER_STAGE;
    typedef struct packed {
        logic [49:0] remainder;
        logic [15:0] quotient;
    } division_t;

    function automatic division_t begin_division(
        input logic signed [48:0] numerator, input logic [32:0] denominator
    );
        logic signed [50:0] offset_value;
        offset_value = 51'(numerator)
                     + ($signed({18'b0, denominator}) >>> 1)
                     + ($signed({18'b0, denominator}) <<< 15);
        begin_division.remainder = offset_value[50] ? '0 : offset_value[49:0];
        begin_division.quotient = '0;
    endfunction

    function automatic division_t divide_bits(
        input division_t partial, input logic [32:0] denominator, input int high_bit
    );
        logic [50:0] difference;
        for (int i = 0; i < BITS_PER_STAGE; i++) begin
            difference = {1'b0, partial.remainder} - ({18'b0, denominator} << (high_bit-i));
            if (!difference[50]) begin
                partial.remainder = difference[49:0];
                partial.quotient[high_bit-i] = 1'b1;
            end
        end
        return partial;
    endfunction

    // Last KV at edge t, final accumulator at t+1, biased dividend at t+2,
    // and result at t+10. A new sequence can finish on every edge. Only
    // reset validity and visible outputs. Invalid internal data is ignored.
    logic [DIV_STAGES:0] norm_valid_q;
    division_t partial_q [0:DIV_STAGES-1][GQA_RATIO][HEAD_DIM];
    logic [32:0] divisor_q [0:DIV_STAGES-1][GQA_RATIO];

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            norm_valid_q <= '0;
        else
            norm_valid_q <= {norm_valid_q[DIV_STAGES-1:0], last_s2_q};
    end

    always_ff @(posedge clk) begin
        if (last_s2_q) begin
            for (int h = 0; h < GQA_RATIO; h++) begin
                divisor_q[0][h] <= run_denom_q[h];
                for (int d = 0; d < HEAD_DIM; d++)
                    partial_q[0][h][d] <= begin_division(run_acc_q[h][d], run_denom_q[h]);
            end
        end
    end

    for (genvar stage = 1; stage < DIV_STAGES; stage++) begin : gen_divide
        localparam int HIGH_BIT = 15 - (stage-1)*BITS_PER_STAGE;
        always_ff @(posedge clk) begin
            if (norm_valid_q[stage-1]) begin
                for (int h = 0; h < GQA_RATIO; h++) begin
                    divisor_q[stage][h] <= divisor_q[stage-1][h];
                    for (int d = 0; d < HEAD_DIM; d++)
                        partial_q[stage][h][d] <= divide_bits(
                            partial_q[stage-1][h][d], divisor_q[stage-1][h], HIGH_BIT);
                end
            end
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (int h = 0; h < GQA_RATIO; h++)
                for (int d = 0; d < HEAD_DIM; d++)
                    attn_out_q[h][d] <= '0;
        end else if (norm_valid_q[DIV_STAGES-1]) begin
            for (int h = 0; h < GQA_RATIO; h++) begin
                for (int d = 0; d < HEAD_DIM; d++) begin
                    division_t result;
                    result = divide_bits(partial_q[DIV_STAGES-1][h][d],
                                         divisor_q[DIV_STAGES-1][h], BITS_PER_STAGE-1);
                    attn_out_q[h][d] <= result.quotient ^ 16'h8000;
                end
            end
        end
    end

    always_comb begin
        step_valid_o = valid_s2_q;
        out_valid_o  = norm_valid_q[DIV_STAGES];
        for (int h = 0; h < GQA_RATIO; h++) begin
            // Saturate the telemetry port only. Scores beyond its range
            // still participate in comparisons and softmax at full precision.
            if (run_max_q[h]>32767) max_score_o[h*16+:16] = 16'sd32767;
            else if (run_max_q[h]<-32767) max_score_o[h*16+:16] = -16'sd32767;
            else max_score_o[h*16+:16] = run_max_q[h][15:0];
            denom_sum_o[h*24 +: 24] = run_denom_q[h] > 33'hffffff ? 24'hffffff : run_denom_q[h][23:0];
            for (int d = 0; d < HEAD_DIM; d++) begin
                attn_out_o[(h*HEAD_DIM + d)*DATA_W +: DATA_W] = attn_out_q[h][d];
            end
        end
    end

    // =========================================================================
    // Formal Verification & Inline SVA Invariants (Yosys SAT & Verilator)
    // =========================================================================
    logic past_valid_q;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) past_valid_q <= 1'b0;
        else        past_valid_q <= 1'b1;
    end

    always_comb begin
        if (rst_n && past_valid_q && valid_s2_q) begin
            assert (run_denom_q[0] >= 24'd32768);
            assert (run_max_q[0] >= prev_max_q[0]);

        end
    end

endmodule
