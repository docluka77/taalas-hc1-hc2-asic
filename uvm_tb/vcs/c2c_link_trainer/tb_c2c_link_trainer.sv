`timescale 1ns / 1ps
// =============================================================================
// Commercial C2C Link Trainer + Exact CRC-16-CCITT + ARQ + Auto-Retrain Testbench
// =============================================================================
module tb_c2c_link_trainer;
    logic clk = 0, rst_n = 0;
    always #5 clk = ~clk;

    logic link_en = 1, peer_detect = 1;
    logic        a_tx_v = 0, a_tx_r;
    logic [63:0] a_tx_d = 0;
    logic        b_rx_v;
    logic [63:0] b_rx_d;
    logic [7:0]  b_rx_s;

    logic        ab_v, ab_ts, ba_v, ba_ts;
    logic [87:0] ab_f, ba_f;
    logic        ab_ack_v, ab_ack_n, ba_ack_v, ba_ack_n;
    logic [7:0]  ab_ack_s, ba_ack_s;
    logic        ab_cred, ba_cred;
    logic        err_inj_ab = 0;

    logic [2:0]  a_lt, b_lt;
    logic        a_up, b_up;
    logic [15:0] a_ret, b_ret, a_txc, b_rxc, a_rep, b_crc;

    taalas_c2c_link_trainer u_die_a (
        .clk_i(clk), .rst_n_i(rst_n), .link_en_i(link_en), .peer_detect_i(peer_detect),
        .tx_flit_valid_i(a_tx_v), .tx_flit_data_i(a_tx_d), .tx_flit_ready_o(a_tx_r),
        .rx_flit_valid_o(), .rx_flit_data_o(), .rx_flit_seq_o(), .rx_credit_return_i(1'b0),
        .phy_tx_valid_o(ab_v), .phy_tx_is_ts_o(ab_ts), .phy_tx_frame_o(ab_f),
        .phy_rx_credit_ret_i(ba_cred),
        .phy_rx_valid_i(ba_v), .phy_rx_is_ts_i(ba_ts), .phy_rx_frame_i(ba_f),
        .link_err_inj_i(1'b0), .phy_tx_credit_ret_o(ab_cred),
        .phy_rx_ack_valid_i(ba_ack_v), .phy_rx_ack_nack_i(ba_ack_n), .phy_rx_ack_seq_i(ba_ack_s),
        .phy_tx_ack_valid_o(ab_ack_v), .phy_tx_ack_nack_o(ab_ack_n), .phy_tx_ack_seq_o(ab_ack_s),
        .lt_state_o(a_lt), .link_up_o(a_up), .retrain_cnt_o(a_ret),
        .replay_active_o(), .rx_crc_err_o(),
        .tx_frame_cnt_o(a_txc), .rx_good_cnt_o(), .llr_replay_cnt_o(a_rep), .crc_err_cnt_o()
    );

    taalas_c2c_link_trainer u_die_b (
        .clk_i(clk), .rst_n_i(rst_n), .link_en_i(link_en), .peer_detect_i(peer_detect),
        .tx_flit_valid_i(1'b0), .tx_flit_data_i(64'd0), .tx_flit_ready_o(),
        .rx_flit_valid_o(b_rx_v), .rx_flit_data_o(b_rx_d), .rx_flit_seq_o(b_rx_s),
        .rx_credit_return_i(b_rx_v),
        .phy_tx_valid_o(ba_v), .phy_tx_is_ts_o(ba_ts), .phy_tx_frame_o(ba_f),
        .phy_rx_credit_ret_i(ab_cred),
        .phy_rx_valid_i(ab_v), .phy_rx_is_ts_i(ab_ts), .phy_rx_frame_i(ab_f),
        .link_err_inj_i(err_inj_ab), .phy_tx_credit_ret_o(ba_cred),
        .phy_rx_ack_valid_i(ab_ack_v), .phy_rx_ack_nack_i(ab_ack_n), .phy_rx_ack_seq_i(ab_ack_s),
        .phy_tx_ack_valid_o(ba_ack_v), .phy_tx_ack_nack_o(ba_ack_n), .phy_tx_ack_seq_o(ba_ack_s),
        .lt_state_o(b_lt), .link_up_o(b_up), .retrain_cnt_o(b_ret),
        .replay_active_o(), .rx_crc_err_o(),
        .tx_frame_cnt_o(), .rx_good_cnt_o(b_rxc), .llr_replay_cnt_o(), .crc_err_cnt_o(b_crc)
    );

    int sent = 0, recvd = 0, errs = 0;
    logic [63:0] exp_q[$];

    always @(posedge clk) begin
        if (rst_n && b_rx_v) begin
            logic [63:0] exp_d;
            if (exp_q.size() == 0) begin
                $display("[FAIL] Unexpected RX flit 0x%016x", b_rx_d);
                errs++;
            end else begin
                exp_d = exp_q.pop_front();
                if (b_rx_d !== exp_d || b_rx_s !== recvd[7:0]) begin
                    $display("[FAIL] Flit %0d mismatch: got=(seq=%0d,0x%016x) exp=(seq=%0d,0x%016x)",
                             recvd, b_rx_s, b_rx_d, recvd[7:0], exp_d);
                    errs++;
                end
                recvd++;
            end
        end
    end

    initial begin
        #25; rst_n = 1;
        // Wait for link training LT_DETECT -> LT_POLLING -> LT_CONFIG -> LT_ACTIVE
        begin : wait_up
            int g = 0;
            while (!(a_up && b_up) && g < 100) begin @(posedge clk); g++; end
            if (!(a_up && b_up)) $fatal(1, "Link failed to train up");
            $display("[OK] C2C Link Trained UP in %0d cycles (a_lt=%0d b_lt=%0d)", g, a_lt, b_lt);
        end

        // Send 96 flits: inject isolated errors (triggers LLR replay) & 3-cycle burst (triggers auto-retrain)
        begin : send_loop
            int cyc_guard = 0;
            while (sent < 96 && cyc_guard < 2000) begin
                cyc_guard++;
                @(negedge clk);
                // Single-cycle bit error at flit 12 and 30 -> LLR Go-Back-N replay
                if ((sent == 12 || sent == 30) && a_tx_r) begin
                    err_inj_ab = 1'b1;
                end else begin
                    err_inj_ab = 1'b0;
                end
                a_tx_v = 1'b1;
                a_tx_d = {32'h5441_0000 + sent, 32'hA5A5_0000 ^ (sent * 32'h01010101)};
                @(posedge clk);
                if (a_tx_v && a_tx_r) begin
                    exp_q.push_back(a_tx_d);
                    sent++;
                end
                // At flit 55, inject consecutive CRC errors on live traffic to force LT_RETRAIN!
                if (sent == 55) begin
                    int b_burst = 0;
                    while (b_burst < 16 && b_ret == 0) begin
                        @(negedge clk);
                        err_inj_ab = 1'b1;
                        a_tx_v     = 1'b1;
                        a_tx_d     = {32'h5441_0000 + sent, 32'hA5A5_0000 ^ (sent * 32'h01010101)};
                        @(posedge clk);
                        if (a_tx_v && a_tx_r) begin
                            exp_q.push_back(a_tx_d);
                            sent++;
                        end
                        b_burst++;
                    end
                    @(negedge clk);
                    err_inj_ab = 1'b0;
                    a_tx_v     = 1'b0;
                    // Wait for auto-retrain to bring link back to LT_ACTIVE
                    begin : wait_retrain
                        int rg = 0;
                        while (!(a_up && b_up) && rg < 100) begin @(posedge clk); rg++; end
                        if (!(a_up && b_up) || b_ret == 0) begin
                            $display("[FAIL] Auto-retrain failed (a_up=%0d b_up=%0d b_ret=%0d)", a_up, b_up, b_ret);
                            errs++;
                        end else begin
                            $display("[OK] C2C Auto-Retrain completed in %0d cycles (a_ret=%0d b_ret=%0d)", rg, a_ret, b_ret);
                        end
                    end
                end
            end
            if (sent < 96) begin
                $display("[FAIL] TX send_loop timeout at sent=%0d recvd=%0d a_lt=%0d b_lt=%0d", sent, recvd, a_lt, b_lt);
                errs++;
            end
        end
        @(negedge clk);
        a_tx_v = 1'b0; err_inj_ab = 1'b0;

        // Wait for all 96 flits to arrive losslessly in order
        begin : drain
            int dg = 0;
            while (recvd < 96 && dg < 300) begin @(posedge clk); dg++; end
        end

        $display("C2C_SUMMARY sent=%0d recvd=%0d replays=%0d crc_errs=%0d retrains_a=%0d retrains_b=%0d errs=%0d",
                 sent, recvd, a_rep, b_crc, a_ret, b_ret, errs);
        if (errs == 0 && recvd == 96 && a_rep >= 2 && b_ret >= 1) begin
            $display("C2C_LINK_TRAINER_PASS");
        end else begin
            $fatal(1, "C2C Link Trainer verification failed");
        end
        $finish;
    end
endmodule
