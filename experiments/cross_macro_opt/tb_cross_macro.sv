`timescale 1ns/1ps
module tb_cross_macro;
    bit clk, rst_n, en_i, we_i;
    logic [1:0]  wr_bank_i;
    logic [11:0] addr_i;
    logic [15:0] wdata_i;
    logic [31:0] act_vec_i;
    logic        v_base, v_opt;
    logic signed [31:0] y_base, y_opt;
    always #10 clk = ~clk;

    cross_macro_base     u_base (.clk, .rst_n, .en_i, .we_i, .wr_bank_i, .addr_i, .wdata_i, .act_vec_i, .valid_o(v_base), .out_o(y_base));
    cross_macro_pipe_opt u_opt  (.clk, .rst_n, .en_i, .we_i, .wr_bank_i, .addr_i, .wdata_i, .act_vec_i, .valid_o(v_opt),  .out_o(y_opt));

    logic [31:0] rng = 32'h9E37_79B9;
    function automatic logic [31:0] rnd();
        rng = rng ^ (rng << 13); rng = rng ^ (rng >> 17); rng = rng ^ (rng << 5);
        return rng;
    endfunction

    logic        v_d1, v_d2;
    logic signed [31:0] y_d1, y_d2;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin v_d1 <= 0; v_d2 <= 0; y_d1 <= 0; y_d2 <= 0; end
        else begin v_d1 <= v_base; v_d2 <= v_d1; y_d1 <= y_base; y_d2 <= y_d1; end
    end

    int checked = 0;
    initial begin
        rst_n = 0; en_i = 0; we_i = 0; wr_bank_i = 0; addr_i = 0; wdata_i = 0; act_vec_i = 0;
        repeat (4) @(negedge clk);
        rst_n = 1;
        repeat (2) @(negedge clk);

        // Preload 64 rows across all 4 real SG13G2 SRAM macros
        for (int r = 0; r < 64; r++) begin
            for (int b = 0; b < 4; b++) begin
                en_i = 1; we_i = 1; wr_bank_i = 2'(b); addr_i = 12'(r);
                wdata_i = (r == 0) ? 16'h807F : rnd()[15:0];
                @(negedge clk);
            end
        end
        en_i = 0; we_i = 0;
        @(negedge clk);

        // Stream 256 reads + compute across all 4 macros and check exact bit-for-bit parity (+2 cyc lag)
        for (int t = 0; t < 256; t++) begin
            en_i = (t % 9 != 0); we_i = 0;
            addr_i = 12'(t & 63);
            act_vec_i = (t == 0) ? 32'h807F_FF01 : rnd();
            @(negedge clk);
            if (v_d2 !== v_opt) $fatal(1, "VALID MISMATCH t=%0d d2=%b opt=%b", t, v_d2, v_opt);
            if (v_opt) begin
                if (y_d2 !== y_opt) $fatal(1, "DATA MISMATCH t=%0d base=%h opt=%h", t, y_d2, y_opt);
                checked++;
            end
        end
        en_i = 0;
        repeat (5) @(negedge clk);
        $display("CROSS_MACRO_4SRAM_EQUIV_PASS checked=%0d", checked);
        $finish;
    end
endmodule
