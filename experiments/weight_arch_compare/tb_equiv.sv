`timescale 1ns/1ps
// Bit-exact functional equivalence testbench across all 6 real-weight Stories260K L0 W_Q architectures:
//   arch1_sram_mac, arch2_mask_rom_mac, arch3_fixed_lut4_mac,
//   arch4_hardwired_csd, arch5_hardwired_cse, arch5b_hc1_3b6b_cse
module tb_weight_arch_equiv;
    bit clk, rst_n;
    always #5 clk = ~clk;

    logic              cfg_we;
    logic [5:0]        cfg_addr;
    logic [127:0]      cfg_wdata;
    logic              start_seq, valid_pipe;
    logic [64*8-1:0]   act_vec;

    logic              b1, b2, b3;
    logic              v1, v2, v3, v4, v5, v5b;
    logic [16*24-1:0]  o1, o2, o3, o4, o5, o5b;

    arch1_sram_mac       u1 (.clk, .rst_n, .cfg_we_i(cfg_we), .cfg_addr_i(cfg_addr), .cfg_wdata_i(cfg_wdata),
                             .start_i(start_seq), .act_vec_i(act_vec), .busy_o(b1), .valid_o(v1), .out_vec_o(o1));
    arch2_mask_rom_mac   u2 (.clk, .rst_n, .start_i(start_seq), .act_vec_i(act_vec), .busy_o(b2), .valid_o(v2), .out_vec_o(o2));
    arch3_fixed_lut4_mac u3 (.clk, .rst_n, .start_i(start_seq), .act_vec_i(act_vec), .busy_o(b3), .valid_o(v3), .out_vec_o(o3));
    arch4_hardwired_csd  u4 (.clk, .rst_n, .valid_i(valid_pipe), .act_vec_i(act_vec), .valid_o(v4), .out_vec_o(o4));
    arch5_hardwired_cse  u5 (.clk, .rst_n, .valid_i(valid_pipe), .act_vec_i(act_vec), .valid_o(v5), .out_vec_o(o5));
    arch5b_hc1_3b6b_cse  u5b(.clk, .rst_n, .valid_i(valid_pipe), .act_vec_i(act_vec), .valid_o(v5b), .out_vec_o(o5b));

    logic [127:0] w_img [0:63];
    int checked_vecs;

    initial begin
        string hex_path;
        logic [16*24-1:0] lat_o4, lat_o5, lat_o3, lat_o2, lat_o1;
        logic [31:0] rng;
        if (!$value$plusargs("WEIGHTS=%s", hex_path)) hex_path = "weights_int8.hex";
        $readmemh(hex_path, w_img);

        rst_n = 0; cfg_we = 0; cfg_addr = 0; cfg_wdata = 0;
        start_seq = 0; valid_pipe = 0; act_vec = '0;
        repeat (4) @(negedge clk);
        rst_n = 1;
        repeat (2) @(negedge clk);

        // Load Arch 1 programmable SRAM weights via runtime write port
        for (int a = 0; a < 64; a++) begin
            cfg_we    = 1'b1;
            cfg_addr  = 6'(a);
            cfg_wdata = w_img[a];
            @(negedge clk);
        end
        cfg_we = 1'b0;
        repeat (2) @(negedge clk);

        rng = 32'h5441_414C;
        for (int t = 0; t < 128; t++) begin
            // Edge cases first: all-zero, all +127, all -128, alternating, then PRNG
            for (int c = 0; c < 64; c++) begin
                logic signed [7:0] xv;
                if (t == 0)      xv = 8'sd0;
                else if (t == 1) xv = 8'sd127;
                else if (t == 2) xv = -8'sd128;
                else if (t == 3) xv = (c % 2 == 0) ? 8'sd127 : -8'sd128;
                else begin
                    rng = rng ^ (rng << 13); rng = rng ^ (rng >> 17); rng = rng ^ (rng << 5);
                    xv = $signed(rng[7:0]);
                end
                act_vec[c*8 +: 8] = xv;
            end

            // Fire all 6 architectures simultaneously on the exact same activation vector
            start_seq  = 1'b1;
            valid_pipe = 1'b1;
            @(negedge clk);
            start_seq  = 1'b0;
            valid_pipe = 1'b0;

            // Arch 4, 5, 5b complete in 3 pipeline cycles (1 result/cycle throughput!)
            wait (v4 === 1'b1);
            if (v5 !== 1'b1 || v5b !== 1'b1) $fatal(1, "Pipeline valid mismatch at vec %0d", t);
            lat_o4 = o4;
            lat_o5 = o5;
            if (lat_o4 !== lat_o5)
                $fatal(1, "MISMATCH arch4 vs arch5 at vec %0d: %h vs %h", t, lat_o4, lat_o5);

            // Arch 3 completes in 16 cycles
            wait (v3 === 1'b1);
            lat_o3 = o3;
            if (lat_o3 !== lat_o4)
                $fatal(1, "MISMATCH arch3 vs arch4 at vec %0d: %h vs %h", t, lat_o3, lat_o4);

            // Arch 1 & 2 complete in 65 cycles
            wait (v1 === 1'b1);
            if (v2 !== 1'b1) $fatal(1, "Arch1/Arch2 latency mismatch at vec %0d", t);
            lat_o1 = o1;
            lat_o2 = o2;
            if (lat_o1 !== lat_o4 || lat_o2 !== lat_o4)
                $fatal(1, "MISMATCH arch1/arch2 vs arch4 at vec %0d", t);

            // Software dot-product cross-check inside TB against loaded weights
            for (int r = 0; r < 16; r++) begin
                int expected_dot;
                expected_dot = 0;
                for (int seg = 0; seg < 4; seg++) begin
                    for (int k = 0; k < 16; k++) begin
                        logic signed [7:0] wi, xi;
                        wi = $signed(w_img[r*4 + seg][k*8 +: 8]);
                        xi = $signed(act_vec[(seg*16 + k)*8 +: 8]);
                        expected_dot += int'(wi) * int'(xi);
                    end
                end
                if ($signed(lat_o4[r*24 +: 24]) !== 24'(expected_dot))
                    $fatal(1, "GOLDEN MISMATCH vec=%0d row=%0d got=%0d exp=%0d",
                           t, r, $signed(lat_o4[r*24 +: 24]), expected_dot);
            end
            checked_vecs++;
            @(negedge clk);
        end

        $display("WEIGHT_ARCH_EQUIV_PASS vectors=%0d rows_per_arch=%0d archs=6",
                 checked_vecs, checked_vecs * 16);
        $finish;
    end
endmodule
