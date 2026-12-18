`timescale 1ns/1ps
// Full-dimension RTL projection verification for Stories15M (D=288, D_FF=768)
// and SmolLM2-135M (D=576, N_HEADS=9, N_KV_HEADS=3, D_FF=1536) at MAC_ROWS=4 and MAC_ROWS=16.
module tb_scaled_layer;
    localparam int D_MODEL    = `SC_D_MODEL;
    localparam int N_HEADS    = `SC_N_HEADS;
    localparam int N_KV_HEADS = `SC_N_KV_HEADS;
    localparam int D_FF       = `SC_D_FF;
    localparam int LANES      = 16;
    localparam int MAC_ROWS   = `SC_MAC_ROWS;

    localparam int HEAD_DIM   = D_MODEL / N_HEADS;
    localparam int KV_DIM     = N_KV_HEADS * HEAD_DIM;

    bit clk, rst_n;
    always #5 clk = ~clk;

    logic start_beat, first_beat, last_beat, out_valid;
    logic [LANES*8-1:0] act_beat;
    logic [MAC_ROWS*LANES*8-1:0] w_beats;
    logic [MAC_ROWS*32-1:0] row_scales, out_q16;

    taalas_scaled_transformer_layer #(
        .D_MODEL(D_MODEL), .N_HEADS(N_HEADS), .N_KV_HEADS(N_KV_HEADS),
        .D_FF(D_FF), .LANES(LANES), .MAC_ROWS(MAC_ROWS)
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .start_beat_i(start_beat), .first_beat_i(first_beat), .last_beat_i(last_beat),
        .act_beat_i(act_beat), .w_beats_i(w_beats), .row_scales_i(row_scales),
        .out_valid_o(out_valid), .out_q16_o(out_q16)
    );

    logic signed [7:0]  x_vec [0:2047];
    logic signed [7:0]  w_buf [0:MAC_ROWS-1][0:2047];
    logic signed [31:0] s_buf [0:MAC_ROWS-1];
    logic [31:0] rng = 32'h1357_9BDF;
    int total_rows_checked, total_macs_checked, total_cycles;

    function automatic logic [31:0] rnd();
        rng = rng ^ (rng << 13); rng = rng ^ (rng >> 17); rng = rng ^ (rng << 5);
        return rng;
    endfunction

    task automatic run_matrix(input string mname, input int out_rows, input int in_cols);
        int beats = (in_cols + LANES - 1) / LANES;
        int start_c = total_cycles;
        for (int c = 0; c < in_cols; c++) x_vec[c] = $signed(rnd()[7:0]);

        for (int r0 = 0; r0 < out_rows; r0 += MAC_ROWS) begin
            int n_act = ((r0 + MAC_ROWS) <= out_rows) ? MAC_ROWS : (out_rows - r0);
            for (int rr = 0; rr < MAC_ROWS; rr++) begin
                s_buf[rr] = $signed({12'd0, rnd()[19:0]}); // positive Q24 scale
                for (int c = 0; c < in_cols; c++) w_buf[rr][c] = $signed(rnd()[7:0]);
            end

            for (int b = 0; b < beats; b++) begin
                start_beat = 1'b1;
                first_beat = (b == 0);
                last_beat  = (b == beats - 1);
                for (int k = 0; k < LANES; k++) begin
                    int idx = b * LANES + k;
                    act_beat[k*8 +: 8] = (idx < in_cols) ? x_vec[idx] : 8'sd0;
                    for (int rr = 0; rr < MAC_ROWS; rr++) begin
                        w_beats[(rr*LANES + k)*8 +: 8] = (idx < in_cols) ? w_buf[rr][idx] : 8'sd0;
                    end
                end
                for (int rr = 0; rr < MAC_ROWS; rr++) row_scales[rr*32 +: 32] = s_buf[rr];
                @(negedge clk);
                total_cycles++;
            end
            start_beat = 1'b0; first_beat = 1'b0; last_beat = 1'b0;

            wait (out_valid === 1'b1);
            // Bit-exact verification of all MAC_ROWS outputs against 64-bit integer reference
            for (int rr = 0; rr < n_act; rr++) begin
                longint signed acc = 0, full_p, rnd_p;
                logic signed [31:0] exp_q16, got_q16;
                for (int c = 0; c < in_cols; c++) acc += longint'(w_buf[rr][c]) * longint'(x_vec[c]);
                full_p = acc * longint'(s_buf[rr]);
                rnd_p  = (full_p + 64'sd8388608) >>> 24;
                if (rnd_p > 64'sd2147483647)       exp_q16 = 32'h7FFFFFFF;
                else if (rnd_p < -64'sd2147483648) exp_q16 = 32'h80000000;
                else                               exp_q16 = rnd_p[31:0];
                got_q16 = $signed(out_q16[rr*32 +: 32]);
                if (got_q16 !== exp_q16)
                    $fatal(1, "MISMATCH %s row=%0d got=%0d exp=%0d", mname, r0 + rr, got_q16, exp_q16);
                total_rows_checked++;
                total_macs_checked += in_cols;
            end
            @(negedge clk);
            total_cycles += 3;
        end
        $display("MATRIX_PASS name=%s shape=%0dx%0d cycles=%0d", mname, out_rows, in_cols, total_cycles - start_c);
    endtask

    initial begin
        rst_n = 0; start_beat = 0; first_beat = 0; last_beat = 0;
        act_beat = '0; w_beats = '0; row_scales = '0;
        repeat (4) @(negedge clk);
        rst_n = 1;
        repeat (2) @(negedge clk);

        // Execute ALL 7 full-dimension projections of one complete Transformer Layer:
        // Q, K, V, O, FFN Gate, FFN Up, FFN Down!
        run_matrix("W_Q",    D_MODEL, D_MODEL);
        run_matrix("W_K",    KV_DIM,  D_MODEL);
        run_matrix("W_V",    KV_DIM,  D_MODEL);
        run_matrix("W_O",    D_MODEL, D_MODEL);
        run_matrix("W_GATE", D_FF,    D_MODEL);
        run_matrix("W_UP",   D_FF,    D_MODEL);
        run_matrix("W_DOWN", D_MODEL, D_FF);

        $display("SCALED_LAYER_PASS d_model=%0d kv_dim=%0d d_ff=%0d mac_rows=%0d rows=%0d macs=%0d cycles=%0d",
                 D_MODEL, KV_DIM, D_FF, MAC_ROWS, total_rows_checked, total_macs_checked, total_cycles);
        $finish;
    end
endmodule
