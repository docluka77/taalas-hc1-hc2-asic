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
    parameter int DATA_W    = 16,
    parameter bit ISOLATE_SCORE_INPUTS = 1'b1,
    parameter bit PIPELINE_SCORE = 1'b0,
    // Single outstanding sequence, as used by Stories. Wait for out_valid
    // before the next sequence. Other clients keep the fully pipelined path.
    parameter bit SINGLE_SEQUENCE = 1'b0,
    // The local KV register already isolates idle memory traffic.
    // In this mode partials are don't-care unless score_valid is high.
    parameter bit FREE_RUN_SCORE = 1'b0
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
    localparam int DOT_GROUP_WIDTH = 4;
    localparam int DOT_GROUPS = (HEAD_DIM + DOT_GROUP_WIDTH - 1) / DOT_GROUP_WIDTH;
    logic signed [DOT_W-1:0] dot [GQA_RATIO];
    logic signed [SCORE_W-1:0] score_s1_d [GQA_RATIO];
    logic score_valid, score_last, score_start, score_scale_log2e;
    logic [15:0] score_scale;
    logic [HEAD_DIM*DATA_W-1:0] score_value;

    function automatic logic signed [DOT_W-1:0] dot_slice(
        input logic [HEAD_DIM*DATA_W-1:0] query_vec, key_vec,
        input int first_lane, lane_count,
        input logic enable
    );
        logic signed [DOT_W-1:0] sum;
        logic signed [15:0] q_word, k_word;
        sum = '0;
        for (int d = first_lane; d < first_lane + lane_count; d++) begin
            q_word = enable ? $signed(query_vec[d*DATA_W+:DATA_W]) : '0;
            k_word = enable ? $signed(key_vec[d*DATA_W+:DATA_W]) : '0;
            sum = sum + q_word*k_word;
        end
        return sum;
    endfunction

    wire score_operands_on = FREE_RUN_SCORE || !ISOLATE_SCORE_INPUTS || kv_valid_i;
    if (PIPELINE_SCORE) begin : gen_score_pipeline
        logic signed [DOT_W-1:0] partial_q [GQA_RATIO][DOT_GROUPS];
        // Advance the control every cycle, including empty sequence starts.
        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                score_valid <= 1'b0;
                score_last <= 1'b0;
                score_start <= 1'b0;
            end else begin
                score_valid <= kv_valid_i;
                score_last <= kv_last_i;
                score_start <= start_seq_i;
            end
        end
        // Data and scaling parameters belong to the same accepted KV beat.
        always_ff @(posedge clk) begin
            if (kv_valid_i) begin
                score_scale <= scale_log2e_q8_8_i;
                score_scale_log2e <= log2e_scale_en_i;
                score_value <= v_shared_i;
            end
        end
        for (genvar h = 0; h < GQA_RATIO; h++) begin : gen_head
            for (genvar g = 0; g < DOT_GROUPS; g++) begin : gen_group
                localparam int FIRST = g * DOT_GROUP_WIDTH;
                localparam int COUNT = (HEAD_DIM - FIRST < DOT_GROUP_WIDTH)
                    ? HEAD_DIM - FIRST : DOT_GROUP_WIDTH;
                always_ff @(posedge clk) begin
                    if (FREE_RUN_SCORE || kv_valid_i)
                        partial_q[h][g] <= dot_slice(q_heads_i[h*HEAD_DIM*DATA_W+:HEAD_DIM*DATA_W],
                                                    k_shared_i, FIRST, COUNT, score_operands_on);
                end
            end
            always_comb begin
                dot[h] = '0;
                for (int g = 0; g < DOT_GROUPS; g++)
                    dot[h] = dot[h] + partial_q[h][g];
            end
        end
    end else begin : gen_score_direct
        assign score_valid = kv_valid_i;
        assign score_last = kv_last_i;
        assign score_start = start_seq_i;
        assign score_scale = scale_log2e_q8_8_i;
        assign score_scale_log2e = log2e_scale_en_i;
        assign score_value = v_shared_i;
        for (genvar h = 0; h < GQA_RATIO; h++) begin : gen_head
            assign dot[h] = dot_slice(q_heads_i[h*HEAD_DIM*DATA_W+:HEAD_DIM*DATA_W],
                                      k_shared_i, 0, HEAD_DIM, score_operands_on);
        end
    end

    always_comb begin
        for (int h = 0; h < GQA_RATIO; h++) begin
            logic signed [16:0] scale;
            logic signed [DOT_W+26:0] scaled;
            scale = $signed({1'b0, score_scale == 0 ? 16'd46 : score_scale});
            scaled = dot[h] * scale;
            if (score_scale_log2e) scaled = (scaled * 10'sd369) >>> 24;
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
            valid_s1_q <= score_valid;
            last_s1_q  <= score_valid && score_last;
            if (score_start && !score_valid) begin
                seq_active_q <= 1'b0;
            end else if (score_valid) begin
                first_tok_s1_q <= score_start || (!seq_active_q);
                seq_active_q   <= score_last ? 1'b0 : 1'b1;
                for (int h = 0; h < GQA_RATIO; h++) begin
                    score_s1_q[h] <= score_s1_d[h];
                end
                for (int d = 0; d < HEAD_DIM; d++) begin
                    v_vec_s1_q[d] <= $signed(score_value[d*DATA_W +: DATA_W]);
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
    logic signed [48:0] prior_acc_q [GQA_RATIO][HEAD_DIM], next_acc_d [GQA_RATIO][HEAD_DIM];
    logic [15:0] factor_d [GQA_RATIO], factor_q [GQA_RATIO];
    logic rescale_d [GQA_RATIO], rescale_q [GQA_RATIO];
    logic signed [15:0] value_q [HEAD_DIM];

    // Exactly one weight is unity. Compute the two possible differences
    // in parallel and evaluate only the non-positive one. On the first
    // beat discard the previous sequence by setting the history weight to 0.
    always_comb begin
        for (int h=0; h<GQA_RATIO; h++) begin
            logic signed [SCORE_W:0] old_delta, new_delta, delta;
            logic [49:0] scaled_den;
            logic [15:0] den_weight;
            logic den_rescale;
            old_delta = run_max_q[h] - score_s1_q[h];
            new_delta = score_s1_q[h] - run_max_q[h];
            rescale_d[h] = first_tok_s1_q || old_delta[SCORE_W];
            next_max_d[h] = rescale_d[h] ? score_s1_q[h] : run_max_q[h];
            delta = rescale_d[h] ? old_delta : new_delta;
            factor_d[h] = first_tok_s1_q || delta < -3840 ? 16'd0 : exp2_pwl_q15(delta[16:0]);
            // The single-sequence path updates the denominator on the same
            // edge as the numerator, cutting the exponential off the MAC.
            den_weight = SINGLE_SEQUENCE ? factor_q[h] : factor_d[h];
            den_rescale = SINGLE_SEQUENCE ? rescale_q[h] : rescale_d[h];
            scaled_den = run_denom_q[h] * den_weight + 50'd16384 + (50'd32768 << 15);
            next_denom_d[h] = den_rescale ? 33'(scaled_den >> 15)
                                           : run_denom_q[h] + 33'(den_weight);
        end
    end

    // Predecode the unsigned weight on the score edge. Each overlapping
    // triple selects 0, +/-A or +/-2A. Bit 15 also contributes A<<16
    // because the eight signed radix-four digits interpret F as signed.
    function automatic logic [23:0] booth_controls(input logic [15:0] f);
        logic [16:0] bits;
        logic [23:0] controls;
        bits={f,1'b0};
        for (int i=0;i<8;i++) begin
            logic [2:0] digit;
            digit=bits[2*i+:3];
            controls[3*i+:3]={digit[2],digit==3 || digit==4,digit[1]^digit[0]};
        end
        return controls;
    endfunction

    function automatic logic [127:0] compress3(input logic [63:0] a,b,c);
        return {a^b^c,((a&b)|(a&c)|(b&c))<<1};
    endfunction

    // Concurrent carry-in candidates avoid a full-width carry chain
    // on the recurrence. Overflow above bit 63 is intentionally dropped.
    function automatic logic [63:0] finish_history(input logic [63:0] a,b);
        logic [24:0] lo;
        logic [20:0] mid0,mid1,mid;
        logic [19:0] hi0,hi1;
        lo={1'b0,a[23:0]}+{1'b0,b[23:0]};
        mid0={1'b0,a[43:24]}+{1'b0,b[43:24]};
        mid1={1'b0,a[43:24]}+{1'b0,b[43:24]}+21'd1;
        hi0=a[63:44]+b[63:44];
        hi1=a[63:44]+b[63:44]+20'd1;
        mid=lo[24] ? mid1 : mid0;
        return {mid[20] ? hi1 : hi0,mid[19:0],lo[23:0]};
    endfunction

    function automatic logic [48:0] rescaled_history(
        input logic signed [48:0] acc, input logic signed [15:0] value,
        input logic high, input logic [23:0] controls
    );
        logic [63:0] pp[8], correction, aligned, top;
        logic [63:0] s[10],c[10],combined;
        // Flipping each sign bit biases the sum by sum(2**(49+2*i)).
        // Cancel the bias modulo 2**64. Bits above 63 are discarded when
        // taking the rounded Q15 result, including on negative products.
        localparam logic [63:0] OFFSET=64'h5556_0000_0000_0000;
        correction='0;
        for (int i=0;i<8;i++) begin
            logic neg,two,one;
            logic [49:0] term;
            {neg,two,one}=controls[3*i+:3];
            term=(({50{one}} & {acc[48],acc}) |
                  ({50{two}} & {acc,1'b0})) ^ {50{neg}};
            pp[i]={14'b0,~term[49],term[48:0]} << (2*i);
            correction[2*i]=neg;
        end
        top=high ? (64'(acc)<<16) : 64'b0;
        aligned=(64'(value)<<30)+64'd16384;
        {s[0],c[0]}=compress3(pp[0],pp[1],pp[2]);
        {s[1],c[1]}=compress3(pp[3],pp[4],pp[5]);
        {s[2],c[2]}=compress3(pp[6],pp[7],OFFSET);
        {s[3],c[3]}=compress3(aligned,top,correction);
        {s[4],c[4]}=compress3(s[0],c[0],s[1]);
        {s[5],c[5]}=compress3(c[1],s[2],c[2]);
        {s[6],c[6]}=compress3(s[4],c[4],s[5]);
        {s[7],c[7]}=compress3(c[5],s[3],c[3]);
        {s[8],c[8]}=compress3(s[6],c[6],s[7]);
        {s[9],c[9]}=compress3(s[8],c[8],c[7]);
        combined=finish_history(s[9],c[9]);
        return combined[63:15];
    endfunction

    // Carry save form of A + V*F modulo 2^49. Reuse the score-side
    // Booth decode. The complemented 17th bit biases each digit by
    // 65536 before alignment, canceled by OFFSET. For a negative
    // digit, the missing +1 is in correction, including digit -0.
    function automatic logic [97:0] csa49(input logic [48:0] x,y,z);
        return {x^y^z,((x&y)|(x&z)|(y&z))<<1};
    endfunction
    function automatic logic [48:0] weighted_sum(
        input logic signed [48:0] acc, input logic signed [15:0] value,
        input logic high, input logic [23:0] controls
    );
        localparam logic [48:0] OFFSET=-49'h5555_0000;
        logic [48:0] pp[8],correction,top,s[10],c[10];
        correction='0;
        for (int i=0;i<8;i++) begin
            logic neg,two,one;
            logic [16:0] term;
            {neg,two,one}=controls[3*i+:3];
            term=(({17{one}} & {value[15],value}) |
                  ({17{two}} & {value,1'b0})) ^ {17{neg}};
            pp[i]={32'b0,~term[16],term[15:0]} << (2*i);
            correction[2*i]=neg;
        end
        top=high ? (49'(value)<<16) : 49'b0;
        {s[0],c[0]}=csa49(pp[0],pp[1],pp[2]);
        {s[1],c[1]}=csa49(pp[3],pp[4],pp[5]);
        {s[2],c[2]}=csa49(pp[6],pp[7],OFFSET);
        {s[3],c[3]}=csa49(acc,top,correction);
        {s[4],c[4]}=csa49(s[0],c[0],s[1]);
        {s[5],c[5]}=csa49(c[1],s[2],c[2]);
        {s[6],c[6]}=csa49(s[4],c[4],s[5]);
        {s[7],c[7]}=csa49(c[5],s[3],c[3]);
        {s[8],c[8]}=csa49(s[6],c[6],s[7]);
        {s[9],c[9]}=csa49(s[8],c[8],c[7]);
        return s[9]+c[9];
    endfunction

    logic [23:0] controls_q [GQA_RATIO];

    // Retiming the numerator separates score/exp from the feedback MAC.
    // The divider samples this same completed sum on the accumulator edge.
    // For a new maximum, round the rescaled history before adding V in Q15.
    // Otherwise preserve the history exactly and weight only V.
    always_comb begin
        for (int h=0; h<GQA_RATIO; h++) begin
            for (int d=0; d<HEAD_DIM; d++) begin
                if (SINGLE_SEQUENCE) begin
                    next_acc_d[h][d] = rescale_q[h]
                        ? rescaled_history(prior_acc_q[h][d],value_q[d],factor_q[h][15],controls_q[h])
                        : weighted_sum(prior_acc_q[h][d],value_q[d],factor_q[h][15],controls_q[h]);
                end else begin
                    logic signed [48:0] operand, shifted_value;
                    logic signed [65:0] product;
                    operand = rescale_q[h] ? prior_acc_q[h][d] : 49'(value_q[d]);
                    shifted_value = 49'(value_q[d]) <<< 15;
                    product = operand * $signed({1'b0, factor_q[h]});
                    next_acc_d[h][d] = rescale_q[h]
                        ? 49'((product + 66'sd16384) >>> 15) + shifted_value
                        : prior_acc_q[h][d] + 49'(product);
                end
            end
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_s2_q <= 1'b0;
            last_s2_q <= 1'b0;
            for (int h=0; h<GQA_RATIO; h++) begin
                run_max_q[h] <= -16'sd32767;
                prev_max_q[h] <= -16'sd32767;
                run_denom_q[h] <= 33'd32768;
                for (int d=0; d<HEAD_DIM; d++)
                    prior_acc_q[h][d] <= '0;
            end
        end else begin
            valid_s2_q <= valid_s1_q;
            last_s2_q <= valid_s1_q && last_s1_q;
            for (int h=0; h<GQA_RATIO; h++) begin
                if (SINGLE_SEQUENCE && valid_s2_q) run_denom_q[h] <= next_denom_d[h];
                if (valid_s2_q)
                    for (int d=0; d<HEAD_DIM; d++)
                        prior_acc_q[h][d] <= next_acc_d[h][d];
                if (valid_s1_q) begin
                    prev_max_q[h] <= first_tok_s1_q ? next_max_d[h] : run_max_q[h];
                    run_max_q[h] <= next_max_d[h];
                    if (!SINGLE_SEQUENCE) run_denom_q[h] <= next_denom_d[h];
                end else if (score_start && !score_valid) begin
                    run_max_q[h] <= -16'sd32767;
                    prev_max_q[h] <= -16'sd32767;
                    run_denom_q[h] <= 33'd32768;
                end
            end
        end
    end

    always_ff @(posedge clk) begin
        if (valid_s1_q) begin
            for (int h=0; h<GQA_RATIO; h++) begin
                factor_q[h] <= factor_d[h];
                if (SINGLE_SEQUENCE) controls_q[h] <= booth_controls(factor_d[h]);
                rescale_q[h] <= rescale_d[h];
            end
            for (int d=0; d<HEAD_DIM; d++)
                value_q[d] <= v_vec_s1_q[d];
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

    // Reduce three aligned operands to two without a serial carry.
    // Evaluate both upper halves while the low 25 bits resolve. For
    // subtraction, complement the shifted step and inject +1 at bit 0.
    function automatic logic [50:0] trial_sum(
        input logic [50:0] a,b,c, input logic cin
    );
        logic [50:0] parity,carry;
        logic [25:0] lo,hi0,hi1;
        parity=a^b^c;
        carry=((a&b)|(a&c)|(b&c))<<1;
        lo={1'b0,parity[24:0]}+{1'b0,carry[24:0]}+26'(cin);
        hi0=parity[50:25]+carry[50:25];
        hi1=parity[50:25]+carry[50:25]+26'd1;
        return {lo[25] ? hi1 : hi0,lo[24:0]};
    endfunction

    // The accumulator itself is the numerator register. On the next edge
    // evaluate the four possible remainders for the first two quotient
    // bits in parallel. For biased dividend B=A+floor(D/2)+32768D the
    // candidates are B-k*16384D. Pick the largest k with nonnegative
    // remainder, clamping negative dividends to zero as before.
    function automatic division_t first_pair(
        input logic signed [48:0] numerator, input logic [32:0] denominator
    );
        logic signed [50:0] a, half_d, step, r0, r1, r2, r3;
        a = 51'(numerator);
        half_d = $signed({18'b0,denominator}) >>> 1;
        step = $signed({18'b0,denominator}) <<< 14;
        r0 = trial_sum(a,half_d,step <<< 1,1'b0);
        r1 = trial_sum(a,half_d,step,1'b0);
        r2 = trial_sum(a,half_d,51'b0,1'b0);
        r3 = trial_sum(a,half_d,~step,1'b1);
        // Candidates decrease monotonically for every unsigned D,
        // including zero. Select the last nonnegative interval.
        return ({66{!r3[50]}} & {r3[49:0],16'hc000})
             | ({66{!r2[50] && r3[50]}} & {r2[49:0],16'h8000})
             | ({66{!r1[50] && r2[50]}} & {r1[49:0],16'h4000})
             | ({66{!r0[50] && r1[50]}} & {r0[49:0],16'h0000});
    endfunction

    // Last KV at edge t, weights at t+1, registered sum at t+2,
    // and result at t+10, plus one cycle when PIPELINE_SCORE is enabled. Only
    // reset validity and visible outputs. Invalid internal data is ignored.
    logic [DIV_STAGES:0] norm_valid_q;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            norm_valid_q <= '0;
        else
            norm_valid_q <= {norm_valid_q[DIV_STAGES-1:0], last_s2_q};
    end

    function automatic logic [15:0] finish_division(
        input division_t partial, input logic [32:0] denominator
    );
        division_t result;
        result = divide_bits(partial, denominator, BITS_PER_STAGE-1);
        return result.quotient ^ 16'h8000;
    endfunction

    // Radix four. Compare all three trial multiples in parallel so the
    // feedback path has only one subtraction. Each head shares the trial
    // and triple registers across its lanes. They shift by two each cycle.
    function automatic division_t next_pair(
        input division_t prev,input logic [49:0] trial, triple
    );
        logic [50:0] r1,r2,r3;
        r1={1'b0,prev.remainder}-{1'b0,trial};
        r2={1'b0,prev.remainder}-({1'b0,trial}<<1);
        r3={1'b0,prev.remainder}-{1'b0,triple};
        if (!r3[50]) next_pair = {r3[49:0],prev.quotient[13:0],2'd3};
        else if (!r2[50]) next_pair = {r2[49:0],prev.quotient[13:0],2'd2};
        else if (!r1[50]) next_pair = {r1[49:0],prev.quotient[13:0],2'd1};
        else next_pair = {prev.remainder,prev.quotient[13:0],2'd0};
    endfunction

    if (SINGLE_SEQUENCE) begin : gen_reuse
        // Completion latency matches the streaming implementation. The
        // first two bits start at the low end and shift up by fourteen.
        always_ff @(posedge clk) if (rst_n && |norm_valid_q[DIV_STAGES-1:0])
            assert (!last_s2_q);
        for (genvar h=0;h<GQA_RATIO;h++) begin : head
            logic [49:0] trial,triple;
            wire [49:0] first_trial={17'b0,run_denom_q[h]}<<12;
            always_ff @(posedge clk) begin
                if (norm_valid_q[0]) begin
                    trial<=first_trial;
                    triple<=first_trial+(first_trial<<1);
                end else if (|norm_valid_q[DIV_STAGES-1:1]) begin
                    trial<=trial>>2;
                    triple<=triple>>2;
                end
            end
            for (genvar d=0;d<HEAD_DIM;d++) begin : lane
                division_t partial;
                wire division_t first=first_pair(prior_acc_q[h][d],run_denom_q[h]);
                wire division_t step=next_pair(partial,trial,triple);
                always_ff @(posedge clk) begin
                    if (norm_valid_q[0])
                        partial<={first.remainder,14'b0,first.quotient[15:14]};
                    else if (|norm_valid_q[DIV_STAGES-2:1]) partial<=step;
                end
                always_ff @(posedge clk or negedge rst_n) begin
                    if (!rst_n) attn_out_q[h][d]<='0;
                    else if (norm_valid_q[DIV_STAGES-1])
                        attn_out_q[h][d]<=step.quotient ^ 16'h8000;
                end
            end
        end
    end else for (genvar h = 0; h < GQA_RATIO; h++) begin : gen_normalize
        // One denominator pipeline is shared by all lanes in this head.
        logic [32:0] divisor_q [0:DIV_STAGES-1];
        always_ff @(posedge clk) begin
            if (last_s2_q) divisor_q[0] <= run_denom_q[h];
            for (int stage = 1; stage < DIV_STAGES; stage++) begin
                if (norm_valid_q[stage-1])
                    divisor_q[stage] <= divisor_q[stage-1];
            end
        end

        for (genvar d = 0; d < HEAD_DIM; d++) begin : gen_lane
            division_t partial_q [1:DIV_STAGES-1];
            always_ff @(posedge clk) begin
                if (norm_valid_q[0])
                    partial_q[1] <= first_pair(prior_acc_q[h][d], divisor_q[0]);
                for (int stage = 2; stage < DIV_STAGES; stage++) begin
                    if (norm_valid_q[stage-1])
                        partial_q[stage] <= divide_bits(partial_q[stage-1],
                            divisor_q[stage-1], 15 - (stage-1)*BITS_PER_STAGE);
                end
            end

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n)
                    attn_out_q[h][d] <= '0;
                else if (norm_valid_q[DIV_STAGES-1])
                    attn_out_q[h][d] <= finish_division(partial_q[DIV_STAGES-1],
                                                       divisor_q[DIV_STAGES-1]);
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

    // Both operands are registered. Sample on every active edge so reset
    // propagation and NBA delta cycles cannot look like completed steps.
    always_ff @(posedge clk) begin
        if (rst_n && past_valid_q && valid_s2_q) begin
            for (int h = 0; h < GQA_RATIO; h++) begin
                assert (run_denom_q[h] >= 24'd32768);
                assert (run_max_q[h] >= prev_max_q[h]);
            end
        end
    end

endmodule
