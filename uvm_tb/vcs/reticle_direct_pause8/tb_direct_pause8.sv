`timescale 1ns/1ps
`include "uvm_macros.svh"
import uvm_pkg::*;

interface direct_pause_if;
    bit finished;
endinterface

class reticle_direct_pause8_test extends uvm_test;
    `uvm_component_utils(reticle_direct_pause8_test)
    virtual direct_pause_if vif;
    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction
    task run_phase(uvm_phase phase);
        phase.raise_objection(this);
        if (!uvm_config_db#(virtual direct_pause_if)::get(this, "", "vif", vif))
            `uvm_fatal("CFG", "missing direct_pause_if")
        wait (vif.finished);
        `uvm_info("NEW_UVM_PASS", "Direct 8-user usr_pause_i dynamic pause/resume verified across 32 layers", UVM_NONE)
        phase.drop_objection(this);
    endtask
endclass

module tb_reticle_direct_pause8;
    localparam int N = 8;
    localparam int POS_PER_USER = 4;
    localparam int TOTAL = N * POS_PER_USER;

    bit clk, rst_n;
    always #5 clk = ~clk;

    logic [N-1:0]      valid, pause, ready;
    logic [20*N-1:0]   ids;
    logic [2:0]        owner;
    logic [11:0]       pos;
    logic              sampled, ar, arready, rvalid;
    logic [31:0]       rd;
    logic [19:0]       result;
    logic [16*N-1:0]   completed;

    taalas_hc1_32layer_reticle_top #(
        .LEGACY_EMBED8(1),
        .NUM_USERS(N),
        .QUEUED_USERS(0),
        .KV_ECC_PIPELINE(1)
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .usr_req_valid_i(valid), .usr_req_ready_o(ready),
        .usr_req_tok_id_i(ids), .usr_pause_i(pause),
        .inter_token_cooldown_i('0),
        .usr_cfg_we_i(1'b0), .usr_cfg_slot_i('0), .usr_cfg_lora_rank_i('0),
        .usr_cfg_lora_alpha_i('0), .usr_cfg_hc2_mode_i(1'b0), .usr_cfg_kv_clear_i(1'b0),
        .s_axi_awaddr(16'h04), .s_axi_awvalid(1'b0), .s_axi_wdata('0),
        .s_axi_wstrb(4'h0), .s_axi_wvalid(1'b0), .s_axi_bready(1'b1),
        .s_axi_araddr(16'h24), .s_axi_arvalid(ar), .s_axi_arready(arready),
        .s_axi_rvalid(rvalid), .s_axi_rdata(rd), .s_axi_rready(1'b1),
        .c2c_ext_en_i(1'b0), .c2c_rx_valid_i(1'b0), .c2c_rx_flit_i('0), .c2c_tx_ready_i(1'b1),
        .token_sampled_pulse_o(sampled), .last_sampled_token_o(result),
        .sampled_user_slot_o(owner), .sampled_user_tok_pos_o(pos),
        .user_completed_cnt_flat_o(completed)
    );

    direct_pause_if vif();
    initial begin
        uvm_config_db#(virtual direct_pause_if)::set(null, "*", "vif", vif);
        run_test();
    end

    int sent[N], done[N], total_sent, total_done, drained, cyc;
    int pause_blocked_cycles, pause_active_grants;

    initial begin
        valid = '0; pause = '0; ids = '0; ar = 1'b0;
        repeat (5) @(negedge clk);
        rst_n = 1'b1;
        repeat (4) @(negedge clk);

        while (drained < TOTAL && cyc < 300000) begin
            // Phase 1 (cyc < 600): pause even users 0,2,4,6 while all 8 request tokens!
            // Phase 2 (600 <= cyc < 1200): pause odd users 1,3,5,7, resume even users!
            // Phase 3 (cyc >= 1200): unpause all users to drain cleanly!
            for (int u = 0; u < N; u++) begin
                if (cyc < 600)       pause[u] = (u % 2 == 0);
                else if (cyc < 1200) pause[u] = (u % 2 == 1);
                else                 pause[u] = 1'b0;

                valid[u] = (sent[u] < POS_PER_USER);
                ids[u*20 +: 20] = 20'((u * 19 + sent[u] * 7 + 5) & 20'hFF);
            end
            ar = (drained < total_done);
            @(posedge clk);
            cyc++;

            for (int u = 0; u < N; u++) begin
                if (pause[u] && ready[u]) begin
                    `uvm_fatal("BUG1_PAUSE_BREACH",
                        $sformatf("Direct mode granted paused user %0d at cycle %0d!", u, cyc))
                end
                if (pause[u] && valid[u]) pause_blocked_cycles++;
                if (valid[u] && ready[u]) begin
                    if (!pause[u]) pause_active_grants++;
                    if (dut.launch_slot !== 3'(u) || dut.launch_tok_pos !== 12'(sent[u]))
                        `uvm_fatal("GRANT_TAG", $sformatf("user=%0d pos=%0d", u, sent[u]))
                    sent[u]++;
                    total_sent++;
                end
            end

            if (sampled) begin
                if (pos !== 12'(done[owner]))
                    `uvm_fatal("POS_ORDER", $sformatf("owner=%0d pos=%0d expected=%0d", owner, pos, done[owner]))
                done[owner]++;
                total_done++;
            end
            if (ar && rvalid) drained++;
            @(negedge clk);
        end

        if (total_sent != TOTAL || total_done != TOTAL || drained != TOTAL)
            `uvm_fatal("INCOMPLETE", $sformatf("sent=%0d done=%0d drained=%0d", total_sent, total_done, drained))
        if (pause_blocked_cycles == 0 || pause_active_grants != TOTAL)
            `uvm_fatal("COVERAGE", "pause window not exercised")
        for (int u = 0; u < N; u++) begin
            if (done[u] != POS_PER_USER || completed[u*16 +: 16] !== 16'(POS_PER_USER))
                `uvm_fatal("USER_DONE", $sformatf("user %0d count mismatch", u))
        end

        $display("DIRECT_PAUSE8_PASS users=%0d pos=%0d tokens=%0d blocked_cycles=%0d cycles=%0d",
                 N, POS_PER_USER, TOTAL, pause_blocked_cycles, cyc);
        vif.finished = 1'b1;
    end
endmodule
