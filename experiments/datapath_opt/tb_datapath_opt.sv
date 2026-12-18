`timescale 1ns/1ps
module tb_datapath_opt;
    bit clk, rst_n;
    always #5 clk = ~clk;

    // 1. RoPE 4-mul vs Gauss 3-mul vs Gauss 3-mul Pipe2
    logic r_vld, r_vo1, r_vo2, r_vo3;
    logic signed [15:0] r_x, r_y, r_c, r_s;
    logic signed [31:0] r_xr1, r_yr1, r_xr2, r_yr2, r_xr3, r_yr3;
    logic r_vo1_d1;
    logic signed [31:0] r_xr1_d1, r_yr1_d1;
    rope_4mul_base        u_r1 (.clk, .rst_n, .valid_i(r_vld), .x_i(r_x), .y_i(r_y), .cos_i(r_c), .sin_i(r_s), .valid_o(r_vo1), .xr_o(r_xr1), .yr_o(r_yr1));
    rope_gauss_3mul       u_r2 (.clk, .rst_n, .valid_i(r_vld), .x_i(r_x), .y_i(r_y), .cos_i(r_c), .sin_i(r_s), .valid_o(r_vo2), .xr_o(r_xr2), .yr_o(r_yr2));
    rope_gauss_3mul_pipe2 u_r3 (.clk, .rst_n, .valid_i(r_vld), .x_i(r_x), .y_i(r_y), .cos_i(r_c), .sin_i(r_s), .valid_o(r_vo3), .xr_o(r_xr3), .yr_o(r_yr3));
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin r_vo1_d1 <= 1'b0; r_xr1_d1 <= '0; r_yr1_d1 <= '0; end
        else begin r_vo1_d1 <= r_vo1; r_xr1_d1 <= r_xr1; r_yr1_d1 <= r_yr1; end
    end

    // 2. Sqrt Radix-2 vs Radix-4
    logic sq_st, sq_d1, sq_d2;
    logic [47:0] sq_rad;
    logic [23:0] sq_o1, sq_o2;
    sqrt_radix2_base u_sq1 (.clk, .rst_n, .start_i(sq_st), .rad_i(sq_rad), .done_o(sq_d1), .root_o(sq_o1));
    sqrt_radix4_opt  u_sq2 (.clk, .rst_n, .start_i(sq_st), .rad_i(sq_rad), .done_o(sq_d2), .root_o(sq_o2));

    // 3. Flash recurrence Base vs Pipe2
    logic fl_clr, fl_vld;
    logic signed [15:0] fl_sc, fl_v, fl_m1, fl_m2;
    logic [23:0] fl_d1, fl_d2;
    logic signed [31:0] fl_n1, fl_n2;
    flash_rec_base  u_fl1 (.clk, .rst_n, .clear_i(fl_clr), .valid_i(fl_vld), .score_i(fl_sc), .v_i(fl_v), .max_o(fl_m1), .denom_o(fl_d1), .num_o(fl_n1));
    flash_rec_pipe2 u_fl2 (.clk, .rst_n, .clear_i(fl_clr), .valid_i(fl_vld), .score_i(fl_sc), .v_i(fl_v), .max_o(fl_m2), .denom_o(fl_d2), .num_o(fl_n2));

    // 4. Scale Base vs Pipe2
    logic sc_vld, sc_vo1, sc_vo2;
    logic signed [31:0] sc_d, sc_s, sc_o1, sc_o2;
    scale_int32_base  u_sc1 (.clk, .rst_n, .valid_i(sc_vld), .dot_i(sc_d), .scale_i(sc_s), .valid_o(sc_vo1), .out_o(sc_o1));
    scale_int32_pipe2 u_sc2 (.clk, .rst_n, .valid_i(sc_vld), .dot_i(sc_d), .scale_i(sc_s), .valid_o(sc_vo2), .out_o(sc_o2));

    // 5. MAC16 Base vs PipeTree
    logic mc_vld, mc_vo1, mc_vo2;
    logic [127:0] mc_x, mc_w;
    logic signed [23:0] mc_o1, mc_o2;
    mac16_comb_base u_mc1 (.clk, .rst_n, .valid_i(mc_vld), .x_i(mc_x), .w_i(mc_w), .valid_o(mc_vo1), .sum_o(mc_o1));
    mac16_pipe_tree u_mc2 (.clk, .rst_n, .valid_i(mc_vld), .x_i(mc_x), .w_i(mc_w), .valid_o(mc_vo2), .sum_o(mc_o2));

    logic [31:0] rng = 32'hCAFE_BABE;
    function automatic logic [31:0] rnd();
        rng = rng ^ (rng << 13); rng = rng ^ (rng >> 17); rng = rng ^ (rng << 5);
        return rng;
    endfunction

    initial begin
        rst_n = 0; r_vld = 0; sq_st = 0; fl_clr = 0; fl_vld = 0; sc_vld = 0; mc_vld = 0;
        repeat (4) @(negedge clk);
        rst_n = 1;
        repeat (2) @(negedge clk);

        // Test 1: RoPE 1000 vectors including signed extremes (-32768, +32767)
        for (int i = 0; i < 1000; i++) begin
            r_vld = 1;
            if (i == 0)      begin r_x = -16'sd32768; r_y = -16'sd32768; r_c = -16'sd32768; r_s = 16'sd32767; end
            else if (i == 1) begin r_x =  16'sd32767; r_y = -16'sd32768; r_c =  16'sd32767; r_s = -16'sd32768; end
            else             begin r_x = rnd(); r_y = rnd(); r_c = rnd(); r_s = rnd(); end
            @(negedge clk);
            if (r_vo1 && (r_vo1 !== r_vo2 || r_xr1 !== r_xr2 || r_yr1 !== r_yr2))
                $fatal(1, "ROPE MISMATCH i=%0d (%0d,%0d) vs (%0d,%0d)", i, r_xr1, r_yr1, r_xr2, r_yr2);
            if (r_vo1_d1 !== r_vo3 || (r_vo3 && (r_xr1_d1 !== r_xr3 || r_yr1_d1 !== r_yr3)))
                $fatal(1, "ROPE_PIPE2 MISMATCH i=%0d (%0d,%0d) vs (%0d,%0d)", i, r_xr1_d1, r_yr1_d1, r_xr3, r_yr3);
        end
        r_vld = 0; repeat (4) @(negedge clk);

        // Test 2: Sqrt 200 values including 0, 1, 2^48-1, perfect squares
        for (int i = 0; i < 200; i++) begin
            logic [23:0] got_r4;
            if (i == 0)      sq_rad = 48'd0;
            else if (i == 1) sq_rad = 48'd1;
            else if (i == 2) sq_rad = 48'hFFFF_FFFF_FFFF;
            else if (i == 3) sq_rad = 48'hFFFF_FE00_0001; // (2^24-1)^2
            else             sq_rad = {rnd()[15:0], rnd()};
            sq_st = 1; @(negedge clk); sq_st = 0;
            wait (sq_d2 === 1'b1);
            got_r4 = sq_o2;
            wait (sq_d1 === 1'b1);
            if (got_r4 !== sq_o1)
                $fatal(1, "SQRT MISMATCH rad=%h r2=%h r4=%h", sq_rad, sq_o1, got_r4);
            @(negedge clk);
        end

        // Test 3: Flash recurrence 128-step sequence (pipe2 lags base by 1 cycle, bit-exact final state!)
        fl_clr = 1; @(negedge clk); fl_clr = 0;
        for (int i = 0; i < 128; i++) begin
            fl_vld = 1;
            fl_sc  = $signed(rnd()[15:0]) >>> 2;
            fl_v   = $signed(rnd()[15:0]) >>> 2;
            @(negedge clk);
        end
        fl_vld = 0; @(negedge clk);
        if (fl_m1 !== fl_m2 || fl_d1 !== fl_d2 || fl_n1 !== fl_n2)
            $fatal(1, "FLASH MISMATCH m=%0d/%0d d=%0d/%0d n=%0d/%0d", fl_m1, fl_m2, fl_d1, fl_d2, fl_n1, fl_n2);

        // Test 4: Scale 500 vectors (pipe2 lags base by 1 cycle, bit-exact!)
        for (int i = 0; i < 500; i++) begin
            logic signed [31:0] lat_b;
            sc_vld = 1;
            if (i == 0)      begin sc_d = -32'sd2147483648; sc_s = -32'sd2147483648; end
            else if (i == 1) begin sc_d =  32'sd2147483647; sc_s =  32'sd16777216; end
            else             begin sc_d = rnd(); sc_s = rnd(); end
            @(negedge clk); sc_vld = 0;
            wait (sc_vo1 === 1'b1); lat_b = sc_o1;
            wait (sc_vo2 === 1'b1);
            if (lat_b !== sc_o2) $fatal(1, "SCALE MISMATCH i=%0d %0d vs %0d", i, lat_b, sc_o2);
            @(negedge clk);
        end

        // Test 5: MAC16 500 vectors (pipe_tree lags comb_base by 1 cycle, bit-exact!)
        for (int i = 0; i < 500; i++) begin
            logic signed [23:0] lat_m;
            mc_vld = 1;
            mc_x = {rnd(), rnd(), rnd(), rnd()};
            mc_w = {rnd(), rnd(), rnd(), rnd()};
            @(negedge clk); mc_vld = 0;
            wait (mc_vo1 === 1'b1); lat_m = mc_o1;
            wait (mc_vo2 === 1'b1);
            if (lat_m !== mc_o2) $fatal(1, "MAC16 MISMATCH i=%0d %0d vs %0d", i, lat_m, mc_o2);
            @(negedge clk);
        end

        $display("DATAPATH_OPT_EQUIV_PASS rope=1000 sqrt=200 flash=128 scale=500 mac16=500");
        $finish;
    end
endmodule
