`timescale 1ns/1ps
// =============================================================================
// Datapath Optimization Benchmark Suite (Baseline vs Optimized Pairs)
// Real IHP SG13G2 Synthesis + OpenROAD 0-DRC PnR + OpenRCX 3-Corner STA + Formality
//   1. RoPE Complex Rotation : rope_4mul_base  vs rope_gauss_3mul (25% fewer multipliers, bit-exact)
//   2. RMSNorm Sqrt Step     : sqrt_radix2_base vs sqrt_radix4_opt (2x faster latency, bit-exact)
//   3. Flash Softmax Step    : flash_rec_base   vs flash_rec_pipe2 (split max/exp2 & rescale, bit-exact)
//   4. Scale Dequant Unit    : scale_int32_base vs scale_int32_pipe2 (bit-exact) vs scale_e8m0_shift (HC2 MXFP4)
//   5. 16-Lane INT8 MAC      : mac16_comb_base  vs mac16_pipe_tree (bit-exact)
// =============================================================================

// --- 1A. Baseline 4-Multiplier RoPE Complex Rotation (Q16.16 * Q1.15 -> Q16.16) ---
module rope_4mul_base (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               valid_i,
    input  logic signed [15:0] x_i,
    input  logic signed [15:0] y_i,
    input  logic signed [15:0] cos_i,
    input  logic signed [15:0] sin_i,
    output logic               valid_o,
    output logic signed [31:0] xr_o,
    output logic signed [31:0] yr_o
);
    logic signed [15:0] x_q, y_q, c_q, s_q;
    logic v_q;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            v_q <= 1'b0; x_q <= '0; y_q <= '0; c_q <= '0; s_q <= '0;
            valid_o <= 1'b0; xr_o <= '0; yr_o <= '0;
        end else begin
            v_q <= valid_i;
            if (valid_i) begin x_q <= x_i; y_q <= y_i; c_q <= cos_i; s_q <= sin_i; end
            valid_o <= v_q;
            if (v_q) begin
                xr_o <= ($signed({{16{x_q[15]}}, x_q}) * $signed({{16{c_q[15]}}, c_q})) -
                        ($signed({{16{y_q[15]}}, y_q}) * $signed({{16{s_q[15]}}, s_q}));
                yr_o <= ($signed({{16{x_q[15]}}, x_q}) * $signed({{16{s_q[15]}}, s_q})) +
                        ($signed({{16{y_q[15]}}, y_q}) * $signed({{16{c_q[15]}}, c_q}));
            end
        end
    end
endmodule

// --- 1B. Optimized Gauss 3-Multiplier RoPE Complex Rotation (Bit-Exact!) ---
// Identity: k1 = c*(x+y), k2 = x*(s-c), k3 = y*(c+s)
//   xr = x*c - y*s = k1 - k3
//   yr = x*s + y*c = k1 + k2
module rope_gauss_3mul (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               valid_i,
    input  logic signed [15:0] x_i,
    input  logic signed [15:0] y_i,
    input  logic signed [15:0] cos_i,
    input  logic signed [15:0] sin_i,
    output logic               valid_o,
    output logic signed [31:0] xr_o,
    output logic signed [31:0] yr_o
);
    logic signed [15:0] x_q, y_q, c_q, s_q;
    logic v_q;
    logic signed [16:0] x_plus_y, s_minus_c, c_plus_s;
    logic signed [33:0] k1, k2, k3;
    assign x_plus_y  = {{1{x_q[15]}}, x_q} + {{1{y_q[15]}}, y_q};
    assign s_minus_c = {{1{s_q[15]}}, s_q} - {{1{c_q[15]}}, c_q};
    assign c_plus_s  = {{1{c_q[15]}}, c_q} + {{1{s_q[15]}}, s_q};
    assign k1 = $signed({{18{c_q[15]}}, c_q}) * $signed({{17{x_plus_y[16]}}, x_plus_y});
    assign k2 = $signed({{18{x_q[15]}}, x_q}) * $signed({{17{s_minus_c[16]}}, s_minus_c});
    assign k3 = $signed({{18{y_q[15]}}, y_q}) * $signed({{17{c_plus_s[16]}}, c_plus_s});

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            v_q <= 1'b0; x_q <= '0; y_q <= '0; c_q <= '0; s_q <= '0;
            valid_o <= 1'b0; xr_o <= '0; yr_o <= '0;
        end else begin
            v_q <= valid_i;
            if (valid_i) begin x_q <= x_i; y_q <= y_i; c_q <= cos_i; s_q <= sin_i; end
            valid_o <= v_q;
            if (v_q) begin
                xr_o <= 32'(k1 - k3);
                yr_o <= 32'(k1 + k2);
            end
        end
    end
endmodule

// --- 1C. Optimized 2-Stage Split-Byte Gauss 3-Multiplier RoPE (Bit-Exact, High-Fmax!) ---
// Splits each 16x17 Gauss product into 16x8(u) + 16x9(s)<<8 partial products registered in Stage 1,
// then recombines xr = k1 - k3 and yr = k1 + k2 mod 2^32 in Stage 2.
module rope_gauss_3mul_pipe2 (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               valid_i,
    input  logic signed [15:0] x_i,
    input  logic signed [15:0] y_i,
    input  logic signed [15:0] cos_i,
    input  logic signed [15:0] sin_i,
    output logic               valid_o,
    output logic signed [31:0] xr_o,
    output logic signed [31:0] yr_o
);
    logic signed [15:0] x_q, y_q, c_q, s_q;
    logic               v1_q, v2_q;
    logic signed [16:0] x_plus_y, s_minus_c, c_plus_s;
    logic signed [24:0] k1_lo_q, k2_lo_q, k3_lo_q;
    logic signed [23:0] k1_hi_q, k2_hi_q, k3_hi_q;

    assign x_plus_y  = {{1{x_q[15]}}, x_q} + {{1{y_q[15]}}, y_q};
    assign s_minus_c = {{1{s_q[15]}}, s_q} - {{1{c_q[15]}}, c_q};
    assign c_plus_s  = {{1{c_q[15]}}, c_q} + {{1{s_q[15]}}, s_q};

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            v1_q <= 1'b0; v2_q <= 1'b0; valid_o <= 1'b0;
            x_q <= '0; y_q <= '0; c_q <= '0; s_q <= '0;
            k1_lo_q <= '0; k2_lo_q <= '0; k3_lo_q <= '0;
            k1_hi_q <= '0; k2_hi_q <= '0; k3_hi_q <= '0;
            xr_o <= '0; yr_o <= '0;
        end else begin
            v1_q <= valid_i;
            if (valid_i) begin x_q <= x_i; y_q <= y_i; c_q <= cos_i; s_q <= sin_i; end
            v2_q <= v1_q;
            if (v1_q) begin
                k1_lo_q <= 25'($signed({{9{c_q[15]}}, c_q}) * $signed({17'd0, x_plus_y[7:0]}));
                k1_hi_q <= 24'($signed({{8{c_q[15]}}, c_q}) * $signed({{15{x_plus_y[16]}}, x_plus_y[16:8]}));
                k2_lo_q <= 25'($signed({{9{x_q[15]}}, x_q}) * $signed({17'd0, s_minus_c[7:0]}));
                k2_hi_q <= 24'($signed({{8{x_q[15]}}, x_q}) * $signed({{15{s_minus_c[16]}}, s_minus_c[16:8]}));
                k3_lo_q <= 25'($signed({{9{y_q[15]}}, y_q}) * $signed({17'd0, c_plus_s[7:0]}));
                k3_hi_q <= 24'($signed({{8{y_q[15]}}, y_q}) * $signed({{15{c_plus_s[16]}}, c_plus_s[16:8]}));
            end
            valid_o <= v2_q;
            if (v2_q) begin
                logic signed [31:0] k1_32, k2_32, k3_32;
                k1_32 = {{7{k1_lo_q[24]}}, k1_lo_q} + {k1_hi_q, 8'd0};
                k2_32 = {{7{k2_lo_q[24]}}, k2_lo_q} + {k2_hi_q, 8'd0};
                k3_32 = {{7{k3_lo_q[24]}}, k3_lo_q} + {k3_hi_q, 8'd0};
                xr_o <= k1_32 - k3_32;
                yr_o <= k1_32 + k2_32;
            end
        end
    end
endmodule

// --- 2A. Baseline Radix-2 Restoring Sqrt Engine (1 bit/cycle, 24 cycles for 48b) ---
module sqrt_radix2_base (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        start_i,
    input  logic [47:0] rad_i,
    output logic        done_o,
    output logic [23:0] root_o
);
    logic        busy_q;
    logic [4:0]  cnt_q;
    logic [47:0] rad_q;
    logic [25:0] rem_q;
    logic [23:0] root_q;

    logic [25:0] next_rem, trial;
    always_comb begin
        next_rem = {rem_q[23:0], rad_q[47:46]};
        trial    = {root_q, 2'b01};
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            busy_q <= 1'b0; cnt_q <= '0; rad_q <= '0; rem_q <= '0; root_q <= '0; done_o <= 1'b0;
        end else begin
            done_o <= 1'b0;
            if (start_i && !busy_q) begin
                busy_q <= 1'b1; cnt_q <= 5'd23; rad_q <= rad_i; rem_q <= '0; root_q <= '0;
            end else if (busy_q) begin
                rad_q <= {rad_q[45:0], 2'b00};
                if (next_rem >= trial) begin
                    rem_q  <= next_rem - trial;
                    root_q <= {root_q[22:0], 1'b1};
                end else begin
                    rem_q  <= next_rem;
                    root_q <= {root_q[22:0], 1'b0};
                end
                if (cnt_q == 5'd0) begin
                    busy_q <= 1'b0;
                    done_o <= 1'b1;
                end else begin
                    cnt_q <= cnt_q - 5'd1;
                end
            end
        end
    end
    assign root_o = root_q;
endmodule

// --- 2B. Optimized Radix-4 (2-Step Unrolled) Restoring Sqrt (2 bits/cycle, 12 cycles, Bit-Exact!) ---
module sqrt_radix4_opt (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        start_i,
    input  logic [47:0] rad_i,
    output logic        done_o,
    output logic [23:0] root_o
);
    logic        busy_q;
    logic [3:0]  cnt_q;
    logic [47:0] rad_q;
    logic [25:0] rem_q;
    logic [23:0] root_q;

    logic [25:0] rem1_in, trial1, rem1_out;
    logic [23:0] root1_out;
    logic [25:0] rem2_in, trial2, rem2_out;
    logic [23:0] root2_out;

    always_comb begin
        rem1_in = {rem_q[23:0], rad_q[47:46]};
        trial1  = {root_q, 2'b01};
        if (rem1_in >= trial1) begin
            rem1_out  = rem1_in - trial1;
            root1_out = {root_q[22:0], 1'b1};
        end else begin
            rem1_out  = rem1_in;
            root1_out = {root_q[22:0], 1'b0};
        end

        rem2_in = {rem1_out[23:0], rad_q[45:44]};
        trial2  = {root1_out, 2'b01};
        if (rem2_in >= trial2) begin
            rem2_out  = rem2_in - trial2;
            root2_out = {root1_out[22:0], 1'b1};
        end else begin
            rem2_out  = rem2_in;
            root2_out = {root1_out[22:0], 1'b0};
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            busy_q <= 1'b0; cnt_q <= '0; rad_q <= '0; rem_q <= '0; root_q <= '0; done_o <= 1'b0;
        end else begin
            done_o <= 1'b0;
            if (start_i && !busy_q) begin
                busy_q <= 1'b1; cnt_q <= 4'd11; rad_q <= rad_i; rem_q <= '0; root_q <= '0;
            end else if (busy_q) begin
                rad_q  <= {rad_q[43:0], 4'b0000};
                rem_q  <= rem2_out;
                root_q <= root2_out;
                if (cnt_q == 4'd0) begin
                    busy_q <= 1'b0;
                    done_o <= 1'b1;
                end else begin
                    cnt_q <= cnt_q - 4'd1;
                end
            end
        end
    end
    assign root_o = root_q;
endmodule

// --- 3A. Baseline Flash Online-Softmax Recurrence Step (Single-Cycle Max + Exp2 + Rescale + Acc) ---
module flash_rec_base (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               clear_i,
    input  logic               valid_i,
    input  logic signed [15:0] score_i,
    input  logic signed [15:0] v_i,
    output logic signed [15:0] max_o,
    output logic [23:0]        denom_o,
    output logic signed [31:0] num_o
);
    logic signed [15:0] max_q;
    logic [23:0]        denom_q;
    logic signed [31:0] num_q;

    function automatic logic [15:0] approx_exp2_q016(input logic [15:0] neg_diff);
        logic [3:0] ish;
        logic [15:0] base;
        begin
            ish = (neg_diff[15:8] > 8'd15) ? 4'd15 : neg_diff[11:8];
            base = 16'hFFFF - {1'b0, neg_diff[7:0], 7'd0};
            approx_exp2_q016 = base >> ish;
        end
    endfunction

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            max_q <= -16'sd32768; denom_q <= 24'd0; num_q <= 32'sd0;
        end else if (clear_i) begin
            max_q <= -16'sd32768; denom_q <= 24'd0; num_q <= 32'sd0;
        end else if (valid_i) begin
            logic signed [15:0] new_max;
            logic [15:0] d_old, d_new, alpha, beta;
            logic [39:0] denom_scaled;
            logic signed [47:0] num_scaled, prod_v;
            new_max = (score_i > max_q) ? score_i : max_q;
            d_old   = (score_i > max_q) ? 16'(score_i - max_q) : 16'd0;
            d_new   = (score_i > max_q) ? 16'd0 : 16'(max_q - score_i);
            alpha   = (d_old == 16'd0) ? 16'hFFFF : approx_exp2_q016(d_old);
            beta    = (d_new == 16'd0) ? 16'hFFFF : approx_exp2_q016(d_new);
            denom_scaled = ({16'd0, denom_q} * {24'd0, alpha}) >> 16;
            num_scaled   = ($signed({{16{num_q[31]}}, num_q}) * $signed({32'd0, alpha})) >>> 16;
            prod_v       = $signed({{32{v_i[15]}}, v_i}) * $signed({32'd0, beta});
            max_q   <= new_max;
            denom_q <= denom_scaled[23:0] + {8'd0, beta};
            num_q   <= num_scaled[31:0] + prod_v[31:0];
        end
    end
    assign max_o = max_q; assign denom_o = denom_q; assign num_o = num_q;
endmodule

// --- 3B. Optimized 2-Stage Pipelined Flash Recurrence (Splits Max/Exp2 from Rescale/MAC) ---
module flash_rec_pipe2 (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               clear_i,
    input  logic               valid_i,
    input  logic signed [15:0] score_i,
    input  logic signed [15:0] v_i,
    output logic signed [15:0] max_o,
    output logic [23:0]        denom_o,
    output logic signed [31:0] num_o
);
    logic signed [15:0] max_s1_q, v_s1_q;
    logic [15:0]        alpha_s1_q, beta_s1_q;
    logic               vld_s1_q, clr_s1_q;
    logic [23:0]        denom_q;
    logic signed [31:0] num_q;

    function automatic logic [15:0] approx_exp2_q016(input logic [15:0] neg_diff);
        logic [3:0] ish;
        logic [15:0] base;
        begin
            ish = (neg_diff[15:8] > 8'd15) ? 4'd15 : neg_diff[11:8];
            base = 16'hFFFF - {1'b0, neg_diff[7:0], 7'd0};
            approx_exp2_q016 = base >> ish;
        end
    endfunction

    // Stage 1: Running max & exp2 factor lookup (breaks long crit path before 32x16 rescale!)
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            max_s1_q <= -16'sd32768; v_s1_q <= '0; alpha_s1_q <= '0; beta_s1_q <= '0;
            vld_s1_q <= 1'b0; clr_s1_q <= 1'b0;
        end else begin
            clr_s1_q <= clear_i;
            if (clear_i) begin
                max_s1_q <= -16'sd32768; vld_s1_q <= 1'b0;
            end else begin
                vld_s1_q <= valid_i;
                if (valid_i) begin
                    logic signed [15:0] new_max;
                    logic [15:0] d_old, d_new;
                    new_max = (score_i > max_s1_q) ? score_i : max_s1_q;
                    d_old   = (score_i > max_s1_q) ? 16'(score_i - max_s1_q) : 16'd0;
                    d_new   = (score_i > max_s1_q) ? 16'd0 : 16'(max_s1_q - score_i);
                    max_s1_q   <= new_max;
                    alpha_s1_q <= (d_old == 16'd0) ? 16'hFFFF : approx_exp2_q016(d_old);
                    beta_s1_q  <= (d_new == 16'd0) ? 16'hFFFF : approx_exp2_q016(d_new);
                    v_s1_q     <= v_i;
                end
            end
        end
    end

    // Stage 2: Rescale & accumulate
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            denom_q <= 24'd0; num_q <= 32'sd0;
        end else if (clr_s1_q) begin
            denom_q <= 24'd0; num_q <= 32'sd0;
        end else if (vld_s1_q) begin
            logic [39:0] denom_scaled;
            logic signed [47:0] num_scaled, prod_v;
            denom_scaled = ({16'd0, denom_q} * {24'd0, alpha_s1_q}) >> 16;
            num_scaled   = ($signed({{16{num_q[31]}}, num_q}) * $signed({32'd0, alpha_s1_q})) >>> 16;
            prod_v       = $signed({{32{v_s1_q[15]}}, v_s1_q}) * $signed({32'd0, beta_s1_q});
            denom_q <= denom_scaled[23:0] + {8'd0, beta_s1_q};
            num_q   <= num_scaled[31:0] + prod_v[31:0];
        end
    end
    assign max_o = max_s1_q; assign denom_o = denom_q; assign num_o = num_q;
endmodule

// --- 4A. Baseline Scale Dequant Unit (Single-Cycle 32x32 Signed Multiply + Rounding Shift) ---
module scale_int32_base (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               valid_i,
    input  logic signed [31:0] dot_i,
    input  logic signed [31:0] scale_i,
    output logic               valid_o,
    output logic signed [31:0] out_o
);
    logic signed [31:0] d_q, s_q;
    logic v_q;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            v_q <= 1'b0; d_q <= '0; s_q <= '0; valid_o <= 1'b0; out_o <= '0;
        end else begin
            v_q <= valid_i;
            if (valid_i) begin d_q <= dot_i; s_q <= scale_i; end
            valid_o <= v_q;
            if (v_q) begin
                logic signed [63:0] p;
                p = $signed({{32{d_q[31]}}, d_q}) * $signed({{32{s_q[31]}}, s_q});
                out_o <= 32'((p + 64'sd8388608) >>> 24);
            end
        end
    end
endmodule

// --- 4B. Optimized 2-Stage Pipelined Scale Dequant (Split 16x32 Partial Products, Bit-Exact!) ---
module scale_int32_pipe2 (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               valid_i,
    input  logic signed [31:0] dot_i,
    input  logic signed [31:0] scale_i,
    output logic               valid_o,
    output logic signed [31:0] out_o
);
    logic signed [31:0] d_q, s_q;
    logic v1_q, v2_q;
    logic signed [48:0] p_lo_q, p_hi_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            v1_q <= 1'b0; v2_q <= 1'b0; valid_o <= 1'b0;
            d_q <= '0; s_q <= '0; p_lo_q <= '0; p_hi_q <= '0; out_o <= '0;
        end else begin
            v1_q <= valid_i;
            if (valid_i) begin d_q <= dot_i; s_q <= scale_i; end
            v2_q <= v1_q;
            if (v1_q) begin
                p_lo_q <= $signed({{17{d_q[31]}}, d_q}) * $signed({33'd0, s_q[15:0]});
                p_hi_q <= $signed({{17{d_q[31]}}, d_q}) * $signed({{33{s_q[31]}}, s_q[31:16]});
            end
            valid_o <= v2_q;
            if (v2_q) begin
                logic signed [63:0] p;
                p = {{15{p_lo_q[48]}}, p_lo_q} + ({{15{p_hi_q[48]}}, p_hi_q} <<< 16);
                out_o <= 32'((p + 64'sd8388608) >>> 24);
            end
        end
    end
endmodule

// --- 4C. HC2 OCP MXFP4 Power-of-Two E8M0 Shared-Exponent Shifter (Zero Multiplier!) ---
module scale_e8m0_shift (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               valid_i,
    input  logic signed [31:0] dot_i,
    input  logic [7:0]         e8m0_scale_i,
    output logic               valid_o,
    output logic signed [31:0] out_o
);
    logic signed [31:0] d_q;
    logic [7:0]         e_q;
    logic v_q;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            v_q <= 1'b0; d_q <= '0; e_q <= '0; valid_o <= 1'b0; out_o <= '0;
        end else begin
            v_q <= valid_i;
            if (valid_i) begin d_q <= dot_i; e_q <= e8m0_scale_i; end
            valid_o <= v_q;
            if (v_q) begin
                if (e_q >= 8'd127) begin
                    logic [4:0] lsh;
                    lsh = ((e_q - 8'd127) > 8'd15) ? 5'd15 : 5'(e_q - 8'd127);
                    out_o <= d_q <<< lsh;
                end else begin
                    logic [4:0] rsh;
                    rsh = ((8'd127 - e_q) > 8'd31) ? 5'd31 : 5'(8'd127 - e_q);
                    out_o <= d_q >>> rsh;
                end
            end
        end
    end
endmodule

// --- 5A. Baseline 16-Lane Combinational INT8 Dot Engine ---
module mac16_comb_base (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               valid_i,
    input  logic [16*8-1:0]    x_i,
    input  logic [16*8-1:0]    w_i,
    output logic               valid_o,
    output logic signed [23:0] sum_o
);
    logic [16*8-1:0] x_q, w_q;
    logic v_q;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            v_q <= 1'b0; x_q <= '0; w_q <= '0; valid_o <= 1'b0; sum_o <= '0;
        end else begin
            v_q <= valid_i;
            if (valid_i) begin x_q <= x_i; w_q <= w_i; end
            valid_o <= v_q;
            if (v_q) begin
                logic signed [23:0] acc;
                acc = 24'sd0;
                for (int k = 0; k < 16; k++) begin
                    logic signed [15:0] p;
                    p = $signed(x_q[k*8 +: 8]) * $signed(w_q[k*8 +: 8]);
                    acc = acc + {{8{p[15]}}, p};
                end
                sum_o <= acc;
            end
        end
    end
endmodule

// --- 5B. Optimized 2-Stage Pipelined 16-Lane INT8 Dot Engine (Registered Products + Balanced Tree) ---
module mac16_pipe_tree (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               valid_i,
    input  logic [16*8-1:0]    x_i,
    input  logic [16*8-1:0]    w_i,
    output logic               valid_o,
    output logic signed [23:0] sum_o
);
    logic [16*8-1:0] x_q, w_q;
    logic signed [15:0] p_q [0:15];
    logic v1_q, v2_q;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            v1_q <= 1'b0; v2_q <= 1'b0; valid_o <= 1'b0; x_q <= '0; w_q <= '0; sum_o <= '0;
            for (int k = 0; k < 16; k++) p_q[k] <= '0;
        end else begin
            v1_q <= valid_i;
            if (valid_i) begin x_q <= x_i; w_q <= w_i; end
            v2_q <= v1_q;
            if (v1_q) begin
                for (int k = 0; k < 16; k++) p_q[k] <= $signed(x_q[k*8 +: 8]) * $signed(w_q[k*8 +: 8]);
            end
            valid_o <= v2_q;
            if (v2_q) begin
                logic signed [18:0] g0, g1, g2, g3;
                g0 = {{3{p_q[0][15]}}, p_q[0]}  + {{3{p_q[1][15]}}, p_q[1]}  + {{3{p_q[2][15]}}, p_q[2]}  + {{3{p_q[3][15]}}, p_q[3]};
                g1 = {{3{p_q[4][15]}}, p_q[4]}  + {{3{p_q[5][15]}}, p_q[5]}  + {{3{p_q[6][15]}}, p_q[6]}  + {{3{p_q[7][15]}}, p_q[7]};
                g2 = {{3{p_q[8][15]}}, p_q[8]}  + {{3{p_q[9][15]}}, p_q[9]}  + {{3{p_q[10][15]}}, p_q[10]} + {{3{p_q[11][15]}}, p_q[11]};
                g3 = {{3{p_q[12][15]}}, p_q[12]} + {{3{p_q[13][15]}}, p_q[13]} + {{3{p_q[14][15]}}, p_q[14]} + {{3{p_q[15][15]}}, p_q[15]};
                sum_o <= ({{5{g0[18]}}, g0} + {{5{g1[18]}}, g1}) + ({{5{g2[18]}}, g2} + {{5{g3[18]}}, g3});
            end
        end
    end
endmodule
