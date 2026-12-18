`timescale 1ns/1ps
`include "uvm_macros.svh"
import uvm_pkg::*;

interface sampling_done_if;
    bit finished;
endinterface

class stories_sampling_test extends uvm_test;
    `uvm_component_utils(stories_sampling_test)
    virtual sampling_done_if done_vif;
    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction
    task run_phase(uvm_phase phase);
        phase.raise_objection(this);
        if (!uvm_config_db#(virtual sampling_done_if)::get(this, "", "done", done_vif))
            `uvm_fatal("CFG", "missing sampling_done_if")
        wait (done_vif.finished);
        `uvm_info("NEW_UVM_PASS", "Stories260K scaled_argmax + 4-mode sampling closed loop complete", UVM_NONE)
        phase.drop_objection(this);
    endtask
endclass

module tb_stories_sampling;
    localparam int ROWS = `STORIES_ROWS;
    localparam int BITS = `STORIES_BITS;
    localparam int VOCAB = 512;

    bit clk, rst_n;
    always #5 clk = ~clk;

    logic cfg_valid_i, cfg_ready_o;
    logic [2:0] cfg_space_i;
    logic [15:0] cfg_addr_i;
    logic [127:0] cfg_data_i;
    logic cmd_valid_i, cmd_ready_o;
    logic [9:0] prompt_len_i, answer_len_i;
    logic stop_eos_i;
    logic [8:0] eos_id_i;
    logic in_valid_i, in_ready_o;
    logic [19:0] token_i;
    logic logit_valid_o, logit_ready_i;
    logic [8:0] logit_id_o;
    logic signed [31:0] logit_o;
    logic out_valid_o, out_ready_i;
    logic [8:0] pos_o, token_o;
    logic answer_o, last_o, error_o, busy_o;

    assign logit_ready_i = 1'b1;
    assign out_ready_i   = 1'b1;

    taalas_stories260k_top #(.MAC_ROWS(ROWS), .HEAD_BITS(BITS)) dut (.*);

    // Hardware scaled_argmax directly observing DUT's live 512-vocab Q16.16 logit stream
    logic               am_valid_o;
    logic [8:0]         am_token_o;
    logic signed [47:0] am_score_o;

    taalas_scaled_argmax #(.ID_WIDTH(9)) u_scaled_argmax (
        .clk     (clk),
        .rst_n   (rst_n),
        .valid_i (logit_valid_o && logit_ready_i),
        .first_i (logit_id_o == 9'd0),
        .last_i  (logit_id_o == 9'd511),
        .dot_i   (logit_o),
        .scale_i (16'd1),
        .valid_o (am_valid_o),
        .token_o (am_token_o),
        .score_o (am_score_o)
    );

    sampling_done_if done_if();
    initial begin
        uvm_config_db#(virtual sampling_done_if)::set(null, "*", "done", done_if);
        run_test();
    end

    // Live capture of last-position logits and hardware argmax cross-check
    logic signed [31:0] cur_logits [0:VOCAB-1];
    bit                 got_am, got_out;
    logic [8:0]         lat_am_tok, lat_dut_tok;
    logic signed [47:0] lat_am_score;
    int                 argmax_checks;
    int                 capture_active;

    always @(posedge clk) begin
        if (!rst_n) begin
            got_am  <= 1'b0;
            got_out <= 1'b0;
        end else if (capture_active) begin
            if (error_o) `uvm_fatal("DUT_ERR", "Unexpected DUT error_o during sampling run")
            if (logit_valid_o && logit_ready_i) begin
                cur_logits[logit_id_o] <= logit_o;
            end
            if (out_valid_o && out_ready_i) begin
                lat_dut_tok <= token_o;
                got_out     <= 1'b1;
            end
            if (am_valid_o) begin
                lat_am_tok   <= am_token_o;
                lat_am_score <= am_score_o;
                got_am       <= 1'b1;
            end
            if (got_am && got_out) begin
                if (lat_am_tok !== lat_dut_tok) begin
                    `uvm_fatal("ARGMAX_MISMATCH",
                        $sformatf("taalas_scaled_argmax=%0d != dut.token_o=%0d", lat_am_tok, lat_dut_tok))
                end
                argmax_checks++;
                got_am  <= 1'b0;
                got_out <= 1'b0;
            end
        end
    end

    // Deterministic xorshift64 PRNG (bit-identical to Python verifier)
    longint unsigned prng_state;
    function automatic longint unsigned next_u64();
        longint unsigned x;
        x = prng_state;
        x = x ^ (x << 13);
        x = x ^ (x >> 7);
        x = x ^ (x << 17);
        prng_state = x;
        return x;
    endfunction

    // Deterministic sampler over all 512 Q16.16 RTL logits
    // mode: 0=GREEDY, 1=TEMP(0.7), 2=TOPK(T=0.8,K=8), 3=TOPP(T=0.8,P=0.9)
    function automatic int sample_from_logits(
        input int mode,
        input logic [8:0] hw_argmax,
        output longint unsigned used_rand
    );
        real vals [0:VOCAB-1];
        real probs [0:VOCAB-1];
        int  order [0:VOCAB-1];
        real max_v, temp, sum_p, u, cdf, cut_p;
        int  k_lim, best_i, tmp_i;
        longint unsigned r64;

        used_rand = 64'd0;
        if (mode == 0) return int'(hw_argmax);

        r64 = next_u64();
        used_rand = r64;
        u = real'(r64 >> 11) * (1.0 / 9007199254740992.0);
        temp = (mode == 1) ? 0.7 : 0.8;

        max_v = real'($signed(cur_logits[0])) / 65536.0;
        for (int i = 0; i < VOCAB; i++) begin
            vals[i] = real'($signed(cur_logits[i])) / 65536.0;
            order[i] = i;
            if (vals[i] > max_v) max_v = vals[i];
        end

        if (mode == 1) begin
            sum_p = 0.0;
            for (int i = 0; i < VOCAB; i++) begin
                probs[i] = $exp((vals[i] - max_v) / temp);
                sum_p += probs[i];
            end
            cdf = 0.0;
            for (int i = 0; i < VOCAB; i++) begin
                cdf += probs[i] / sum_p;
                if (cdf >= u) return i;
            end
            return VOCAB - 1;
        end

        // Exact stable descending selection sort by signed integer logit (ties keep lower ID)
        k_lim = (mode == 2) ? 8 : VOCAB;
        for (int i = 0; i < k_lim; i++) begin
            best_i = i;
            for (int j = i + 1; j < VOCAB; j++) begin
                if ($signed(cur_logits[order[j]]) > $signed(cur_logits[order[best_i]]) ||
                    ($signed(cur_logits[order[j]]) == $signed(cur_logits[order[best_i]]) &&
                     order[j] < order[best_i])) begin
                    best_i = j;
                end
            end
            tmp_i = order[i]; order[i] = order[best_i]; order[best_i] = tmp_i;
        end

        if (mode == 2) begin
            sum_p = 0.0;
            for (int i = 0; i < 8; i++) begin
                probs[i] = $exp((vals[order[i]] - max_v) / temp);
                sum_p += probs[i];
            end
            cdf = 0.0;
            for (int i = 0; i < 8; i++) begin
                cdf += probs[i] / sum_p;
                if (cdf >= u) return order[i];
            end
            return order[7];
        end

        // Mode 3: Top-P (P = 0.90) nucleus over sorted order
        sum_p = 0.0;
        for (int i = 0; i < VOCAB; i++) begin
            probs[i] = $exp((vals[order[i]] - max_v) / temp);
            sum_p += probs[i];
        end
        cut_p = 0.0;
        k_lim = VOCAB;
        for (int i = 0; i < VOCAB; i++) begin
            cut_p += probs[i] / sum_p;
            if (cut_p >= 0.9) begin
                k_lim = i + 1;
                break;
            end
        end
        sum_p = 0.0;
        for (int i = 0; i < k_lim; i++) sum_p += probs[i];
        cdf = 0.0;
        for (int i = 0; i < k_lim; i++) begin
            cdf += probs[i] / sum_p;
            if (cdf >= u) return order[i];
        end
        return order[k_lim - 1];
    endfunction

    task automatic run_prefix(input int seq_len, input int seq_buf [0:127], output logic [8:0] out_argmax);
        while (!cmd_ready_o) @(negedge clk);
        prompt_len_i = 10'(seq_len);
        answer_len_i = 10'd1;
        stop_eos_i   = 1'b0;
        eos_id_i     = 9'd2;
        cmd_valid_i  = 1'b1;
        @(negedge clk);
        cmd_valid_i  = 1'b0;

        for (int i = 0; i < seq_len; i++) begin
            while (!in_ready_o) @(negedge clk);
            token_i    = 20'(seq_buf[i]);
            in_valid_i = 1'b1;
            @(negedge clk);
            in_valid_i = 1'b0;
        end
        while (busy_o) @(negedge clk);
        repeat (4) @(negedge clk);
        out_argmax = lat_am_tok;
    endtask

    initial begin
        string root, out_path, mode_name;
        int f, fo, n, plen, steps, next_tok;
        int prompt_ids [0:127];
        int seq_buf [0:127];
        logic [8:0] hw_argmax;
        longint unsigned used_r;

        if (!$value$plusargs("ROOT=%s", root)) `uvm_fatal("CFG", "missing +ROOT=")
        if (!$value$plusargs("OUT=%s", out_path)) out_path = "sampling_events.txt";
        if (!$value$plusargs("STEPS=%d", steps)) steps = 16;

        rst_n = 0; cfg_valid_i = 0; cmd_valid_i = 0; in_valid_i = 0; capture_active = 0;
        repeat (4) @(negedge clk);
        rst_n = 1;
        repeat (2) @(negedge clk);

        // Load real Stories260K image (INT8 or INT10)
        f = $fopen({root, "/image.txt"}, "r");
        if (!f) `uvm_fatal("FILE", "missing image.txt")
        n = 0;
        while ($fscanf(f, "%d %d %h", cfg_space_i, cfg_addr_i, cfg_data_i) == 3) begin
            cfg_valid_i = 1;
            if (!cfg_ready_o) `uvm_fatal("CFG", "cfg_ready_o deasserted")
            @(negedge clk);
            if (error_o) `uvm_fatal("CFG", "cfg error_o")
            n++;
        end
        cfg_valid_i = 0; $fclose(f);
        repeat (4) @(negedge clk);
        if (!cmd_ready_o) `uvm_fatal("CFG", "cmd_ready_o not ready after load")

        // Read prompt IDs
        f = $fopen({root, "/prompt.txt"}, "r");
        if (!f) `uvm_fatal("FILE", "missing prompt.txt")
        if ($fscanf(f, "%d", plen) != 1 || plen < 1 || plen > 64) `uvm_fatal("FILE", "bad prompt len")
        for (int i = 0; i < plen; i++) begin
            if ($fscanf(f, "%d", prompt_ids[i]) != 1) `uvm_fatal("FILE", "short prompt")
        end
        $fclose(f);

        fo = $fopen(out_path, "w");
        if (!fo) `uvm_fatal("FILE", "cannot open output trace")
        $fdisplay(fo, "CONFIG rows=%0d bits=%0d plen=%0d steps=%0d", ROWS, BITS, plen, steps);

        capture_active = 1;
        for (int mode = 0; mode < 4; mode++) begin
            case (mode)
                0: mode_name = "GREEDY";
                1: mode_name = "TEMP";
                2: mode_name = "TOPK";
                3: mode_name = "TOPP";
            endcase
            prng_state = 64'h9E37_79B9_7F4A_7C15 ^ (64'(mode + 1) * 64'hBF58_476D_1CE4_E5B9);
            for (int i = 0; i < plen; i++) seq_buf[i] = prompt_ids[i];

            for (int s = 0; s < steps; s++) begin
                run_prefix(plen + s, seq_buf, hw_argmax);
                next_tok = sample_from_logits(mode, hw_argmax, used_r);
                $fdisplay(fo, "STEP %s %0d %0d %0d %0d %016h",
                          mode_name, s, plen + s - 1, hw_argmax, next_tok, used_r);
                for (int v = 0; v < VOCAB; v++) begin
                    $fdisplay(fo, "L %0d %0d", v, $signed(cur_logits[v]));
                end
                seq_buf[plen + s] = next_tok;
            end
            $display("SAMPLING_MODE_DONE mode=%s steps=%0d argmax_checks=%0d", mode_name, steps, argmax_checks);
        end

        $fclose(fo);
        $display("SAMPLING_TOTAL argmax_checks=%0d", argmax_checks);
        done_if.finished = 1;
    end
endmodule
