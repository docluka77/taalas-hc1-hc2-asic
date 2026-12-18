`timescale 1ns/1ps
module tb_stories_r4_cmp;
    bit clk, rst_n;
    always #10 clk = ~clk;
    logic cfg_v, cmd_v, in_v0, in_v1;
    logic [2:0] cfg_s; logic [15:0] cfg_a; logic [127:0] cfg_d;
    logic [9:0] plen, alen; logic seos; logic [8:0] eosid;
    logic [19:0] tin0, tin1;
    logic cr0, cr1, mr0, mr1, ir0, ir1, lv0, lv1, ov0, ov1, a0, a1, ls0, ls1, e0, e1, b0, b1;
    logic [8:0] lid0, lid1, tok0, tok1, pos0, pos1;
    logic signed [31:0] lgt0, lgt1;

    taalas_stories260k_top #(.MAC_ROWS(4), .HEAD_BITS(10), .OPT_SQRT_RADIX4(0)) u_base (
        .clk, .rst_n, .cfg_valid_i(cfg_v), .cfg_ready_o(cr0), .cfg_space_i(cfg_s), .cfg_addr_i(cfg_a), .cfg_data_i(cfg_d),
        .cmd_valid_i(cmd_v), .cmd_ready_o(mr0), .prompt_len_i(plen), .answer_len_i(alen), .stop_eos_i(seos), .eos_id_i(eosid),
        .in_valid_i(in_v0), .in_ready_o(ir0), .token_i(tin0),
        .logit_valid_o(lv0), .logit_ready_i(1'b1), .logit_id_o(lid0), .logit_o(lgt0),
        .out_valid_o(ov0), .out_ready_i(1'b1), .token_o(tok0), .pos_o(pos0), .answer_o(a0), .last_o(ls0), .error_o(e0), .busy_o(b0)
    );
    taalas_stories260k_top #(.MAC_ROWS(4), .HEAD_BITS(10), .OPT_SQRT_RADIX4(1)) u_opt (
        .clk, .rst_n, .cfg_valid_i(cfg_v), .cfg_ready_o(cr1), .cfg_space_i(cfg_s), .cfg_addr_i(cfg_a), .cfg_data_i(cfg_d),
        .cmd_valid_i(cmd_v), .cmd_ready_o(mr1), .prompt_len_i(plen), .answer_len_i(alen), .stop_eos_i(seos), .eos_id_i(eosid),
        .in_valid_i(in_v1), .in_ready_o(ir1), .token_i(tin1),
        .logit_valid_o(lv1), .logit_ready_i(1'b1), .logit_id_o(lid1), .logit_o(lgt1),
        .out_valid_o(ov1), .out_ready_i(1'b1), .token_o(tok1), .pos_o(pos1), .answer_o(a1), .last_o(ls1), .error_o(e1), .busy_o(b1)
    );

    typedef struct { logic [8:0] id; logic signed [31:0] val; } lgt_t;
    lgt_t q0[$], q1[$];
    logic [8:0] tq0[$], tq1[$];
    int prompt[6] = '{1, 403, 407, 261, 378, 432};
    int pidx0, pidx1, cyc, c0_start, c0_end, c1_end;
    bit done0, done1;

    always @(posedge clk) if (rst_n) begin
        cyc++;
        if (lv0) q0.push_back('{lid0, lgt0});
        if (lv1) q1.push_back('{lid1, lgt1});
        if (ov0) begin tq0.push_back(tok0); if (ls0) begin c0_end = cyc; done0 = 1; end end
        if (ov1) begin tq1.push_back(tok1); if (ls1) begin c1_end = cyc; done1 = 1; end end
        if (e0 || e1) $fatal(1, "ERR e0=%b e1=%b", e0, e1);
    end
    always @(negedge clk) begin
        if (!rst_n) begin in_v0 = 0; in_v1 = 0; tin0 = 0; tin1 = 0; pidx0 = 0; pidx1 = 0; end
        else begin
            if (ir0 && pidx0 < 6) begin in_v0 = 1; tin0 = prompt[pidx0]; pidx0++; end else in_v0 = 0;
            if (ir1 && pidx1 < 6) begin in_v1 = 1; tin1 = prompt[pidx1]; pidx1++; end else in_v1 = 0;
        end
    end

    initial begin
        string img_path;
        int fd, sp, ad;
        logic [127:0] wd;
        if (!$value$plusargs("IMAGE=%s", img_path)) $fatal(1, "Missing +IMAGE");
        rst_n = 0; cfg_v = 0; cmd_v = 0;
        repeat (5) @(negedge clk);
        rst_n = 1;
        repeat (3) @(negedge clk);
        fd = $fopen(img_path, "r");
        if (fd == 0) $fatal(1, "Cannot open %s", img_path);
        while ($fscanf(fd, "%d %d %h\n", sp, ad, wd) == 3) begin
            cfg_v = 1; cfg_s = sp[2:0]; cfg_a = ad[15:0]; cfg_d = wd;
            @(negedge clk);
        end
        $fclose(fd);
        cfg_v = 0;
        repeat (8) @(negedge clk);
        plen = 10'd6; alen = 10'd16; seos = 1'b0; eosid = 9'd2;
        cmd_v = 1; c0_start = cyc;
        @(negedge clk);
        cmd_v = 0;
        wait (done0 && done1);
        repeat (5) @(negedge clk);
        if (q0.size() != q1.size() || tq0.size() != tq1.size())
            $fatal(1, "SIZE MISMATCH lgt=%0d/%0d tok=%0d/%0d", q0.size(), q1.size(), tq0.size(), tq1.size());
        for (int i = 0; i < q0.size(); i++) begin
            if (q0[i].id !== q1[i].id || q0[i].val !== q1[i].val)
                $fatal(1, "LOGIT MISMATCH i=%0d (%0d,%h) vs (%0d,%h)", i, q0[i].id, q0[i].val, q1[i].id, q1[i].val);
        end
        for (int i = 0; i < tq0.size(); i++) begin
            if (tq0[i] !== tq1[i]) $fatal(1, "TOK MISMATCH i=%0d %0d vs %0d", i, tq0[i], tq1[i]);
        end
        $display("STORIES260K_INT10_RADIX4_BITEXACT_PASS positions=%0d logits=%0d base_cyc=%0d opt_cyc=%0d saved_cyc=%0d saved_per_tok=%0d",
                 tq0.size(), q0.size(), c0_end - c0_start, c1_end - c0_start,
                 (c0_end - c1_end), (c0_end - c1_end) / tq0.size());
        $finish;
    end
endmodule
