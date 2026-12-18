`timescale 1ns/1ps
`include "uvm_macros.svh"
import uvm_pkg::*;

interface depth1024_if;
    bit finished;
endinterface

class hc1_multidie4x8_depth1024_test extends uvm_test;
    `uvm_component_utils(hc1_multidie4x8_depth1024_test)
    virtual depth1024_if vif;
    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction
    task run_phase(uvm_phase phase);
        phase.raise_objection(this);
        if (!uvm_config_db#(virtual depth1024_if)::get(this, "", "vif", vif))
            `uvm_fatal("CFG", "missing depth1024_if")
        wait (vif.finished);
        `uvm_info("NEW_UVM_PASS",
            "4-Die x 8-Layer (32-Layer) 64-User LIVE 1024-Depth + Attention Sink Wrap (1023->4) + Row-65535 SEC/DED + 4-Die Clear matched independent Python golden bit-for-bit!",
            UVM_NONE)
        phase.drop_objection(this);
    endtask
endclass

module tb_hc1_multidie4x8_depth1024;
    localparam int N = 64;
    localparam int W = 6;
    localparam int DEPTH = 1024;
    localparam int MAX_ROW = 63 * DEPTH + 1023; // Physical row 65,535!

    bit clk, rst_n;
    always #5 clk = ~clk;

    logic [N-1:0]      usr_valid, usr_pause, d0_ready;
    logic [20*N-1:0]   usr_ids;
    logic              cfg_we, cfg_kv_clear;
    logic [W-1:0]      cfg_slot;

    logic [2:0]        c2c_v, c2c_r, c2c_r_gated, c2c_bp_mask;
    logic [127:0]      c2c_flit [0:2];
    logic [11:0]       c2c_pos  [0:2];
    logic [3:0]        die_clear_busy, die_busy;

    logic              d3_sampled, d3_ded, d3_ar, d3_arready, d3_rvalid;
    logic [W-1:0]      d3_owner;
    logic [11:0]       d3_pos;
    logic [19:0]       d3_result;
    logic [31:0]       d3_rd;

    assign c2c_r_gated = c2c_r & c2c_bp_mask;

    // --- 4 Physical Dies x 8 Layers = 32-Layer C2C Cascade (64 Users x 1024 Depth) ---
    taalas_hc1_32layer_reticle_top #(
        .NUM_LAYERS_PARAM(8), .LAYER_BASE(0), .NUM_USERS(N), .QUEUED_USERS(1),
        .KV_CONTEXT_DEPTH(DEPTH), .KV_ECC_PIPELINE(1), .LEGACY_EMBED8(1),
        .C2C_RX_EN(1'b0), .C2C_TX_EN(1'b1)
    ) u_die0 (
        .clk(clk), .rst_n(rst_n),
        .s_axi_awaddr('0), .s_axi_awvalid(1'b0), .s_axi_wdata('0), .s_axi_wstrb('0),
        .s_axi_wvalid(1'b0), .s_axi_bready(1'b1), .s_axi_araddr('0), .s_axi_arvalid(1'b0), .s_axi_rready(1'b1),
        .usr_cfg_we_i(cfg_we), .usr_cfg_slot_i(cfg_slot), .usr_cfg_lora_rank_i('0),
        .usr_cfg_lora_alpha_i('0), .usr_cfg_hc2_mode_i(1'b0), .usr_cfg_kv_clear_i(cfg_kv_clear),
        .usr_req_valid_i(usr_valid), .usr_req_ready_o(d0_ready),
        .usr_req_tok_id_i(usr_ids), .usr_pause_i(usr_pause), .inter_token_cooldown_i('0),
        .c2c_ext_en_i(1'b0), .c2c_rx_valid_i(1'b0), .c2c_rx_flit_i('0), .c2c_rx_tok_pos_i('0),
        .c2c_tx_valid_o(c2c_v[0]), .c2c_tx_ready_i(c2c_r_gated[0]),
        .c2c_tx_flit_o(c2c_flit[0]), .c2c_tx_tok_pos_o(c2c_pos[0]),
        .kv_clear_busy_o(die_clear_busy[0]), .chip_busy_o(die_busy[0])
    );

    taalas_hc1_32layer_reticle_top #(
        .NUM_LAYERS_PARAM(8), .LAYER_BASE(8), .NUM_USERS(N), .QUEUED_USERS(1),
        .KV_CONTEXT_DEPTH(DEPTH), .KV_ECC_PIPELINE(1), .LEGACY_EMBED8(1),
        .C2C_RX_EN(1'b1), .C2C_TX_EN(1'b1)
    ) u_die1 (
        .clk(clk), .rst_n(rst_n),
        .s_axi_awaddr('0), .s_axi_awvalid(1'b0), .s_axi_wdata('0), .s_axi_wstrb('0),
        .s_axi_wvalid(1'b0), .s_axi_bready(1'b1), .s_axi_araddr('0), .s_axi_arvalid(1'b0), .s_axi_rready(1'b1),
        .usr_cfg_we_i(cfg_we), .usr_cfg_slot_i(cfg_slot), .usr_cfg_lora_rank_i('0),
        .usr_cfg_lora_alpha_i('0), .usr_cfg_hc2_mode_i(1'b0), .usr_cfg_kv_clear_i(cfg_kv_clear),
        .usr_req_valid_i('0), .usr_req_tok_id_i('0), .usr_pause_i('0), .inter_token_cooldown_i('0),
        .c2c_ext_en_i(1'b0),
        .c2c_rx_valid_i(c2c_v[0] && c2c_bp_mask[0]), .c2c_rx_ready_o(c2c_r[0]),
        .c2c_rx_flit_i(c2c_flit[0]), .c2c_rx_tok_pos_i(c2c_pos[0]),
        .c2c_tx_valid_o(c2c_v[1]), .c2c_tx_ready_i(c2c_r_gated[1]),
        .c2c_tx_flit_o(c2c_flit[1]), .c2c_tx_tok_pos_o(c2c_pos[1]),
        .kv_clear_busy_o(die_clear_busy[1]), .chip_busy_o(die_busy[1])
    );

    taalas_hc1_32layer_reticle_top #(
        .NUM_LAYERS_PARAM(8), .LAYER_BASE(16), .NUM_USERS(N), .QUEUED_USERS(1),
        .KV_CONTEXT_DEPTH(DEPTH), .KV_ECC_PIPELINE(1), .LEGACY_EMBED8(1),
        .C2C_RX_EN(1'b1), .C2C_TX_EN(1'b1)
    ) u_die2 (
        .clk(clk), .rst_n(rst_n),
        .s_axi_awaddr('0), .s_axi_awvalid(1'b0), .s_axi_wdata('0), .s_axi_wstrb('0),
        .s_axi_wvalid(1'b0), .s_axi_bready(1'b1), .s_axi_araddr('0), .s_axi_arvalid(1'b0), .s_axi_rready(1'b1),
        .usr_cfg_we_i(cfg_we), .usr_cfg_slot_i(cfg_slot), .usr_cfg_lora_rank_i('0),
        .usr_cfg_lora_alpha_i('0), .usr_cfg_hc2_mode_i(1'b0), .usr_cfg_kv_clear_i(cfg_kv_clear),
        .usr_req_valid_i('0), .usr_req_tok_id_i('0), .usr_pause_i('0), .inter_token_cooldown_i('0),
        .c2c_ext_en_i(1'b0),
        .c2c_rx_valid_i(c2c_v[1] && c2c_bp_mask[1]), .c2c_rx_ready_o(c2c_r[1]),
        .c2c_rx_flit_i(c2c_flit[1]), .c2c_rx_tok_pos_i(c2c_pos[1]),
        .c2c_tx_valid_o(c2c_v[2]), .c2c_tx_ready_i(c2c_r_gated[2]),
        .c2c_tx_flit_o(c2c_flit[2]), .c2c_tx_tok_pos_o(c2c_pos[2]),
        .kv_clear_busy_o(die_clear_busy[2]), .chip_busy_o(die_busy[2])
    );

    taalas_hc1_32layer_reticle_top #(
        .NUM_LAYERS_PARAM(8), .LAYER_BASE(24), .NUM_USERS(N), .QUEUED_USERS(1),
        .KV_CONTEXT_DEPTH(DEPTH), .KV_ECC_PIPELINE(1), .LEGACY_EMBED8(1),
        .C2C_RX_EN(1'b1), .C2C_TX_EN(1'b0)
    ) u_die3 (
        .clk(clk), .rst_n(rst_n),
        .s_axi_awaddr('0), .s_axi_awvalid(1'b0), .s_axi_wdata('0), .s_axi_wstrb('0),
        .s_axi_wvalid(1'b0), .s_axi_bready(1'b1),
        .s_axi_araddr(16'h24), .s_axi_arvalid(d3_ar), .s_axi_arready(d3_arready),
        .s_axi_rvalid(d3_rvalid), .s_axi_rdata(d3_rd), .s_axi_rready(1'b1),
        .usr_cfg_we_i(cfg_we), .usr_cfg_slot_i(cfg_slot), .usr_cfg_lora_rank_i('0),
        .usr_cfg_lora_alpha_i('0), .usr_cfg_hc2_mode_i(1'b0), .usr_cfg_kv_clear_i(cfg_kv_clear),
        .usr_req_valid_i('0), .usr_req_tok_id_i('0), .usr_pause_i('0), .inter_token_cooldown_i('0),
        .c2c_ext_en_i(1'b0),
        .c2c_rx_valid_i(c2c_v[2] && c2c_bp_mask[2]), .c2c_rx_ready_o(c2c_r[2]),
        .c2c_rx_flit_i(c2c_flit[2]), .c2c_rx_tok_pos_i(c2c_pos[2]),
        .c2c_tx_ready_i(1'b1),
        .token_sampled_pulse_o(d3_sampled), .sampled_ecc_ded_o(d3_ded),
        .last_sampled_token_o(d3_result), .sampled_user_slot_o(d3_owner),
        .sampled_user_tok_pos_o(d3_pos),
        .kv_clear_busy_o(die_clear_busy[3]), .chip_busy_o(die_busy[3])
    );

    depth1024_if vif();
    initial begin
        uvm_config_db#(virtual depth1024_if)::set(null, "*", "vif", vif);
        run_test();
    end

    typedef struct {
        int          phase;
        int          user;
        int          pos;
        logic [19:0] tid;
        logic [19:0] exp_tok;
        logic        exp_ded;
        int          fault;
    } vec_t;

    vec_t all_vecs[$];
    vec_t exp_q [0:N-1][$];
    int cyc, ret_cnt, ded_cnt, pending_reads;
    int c2c_transfers[3], c2c_stalls[3];

    always @(posedge clk) if (rst_n) begin
        cyc++;
        for (int u = 0; u < N; u++) begin
            if (u_die0.dispatch[u] && usr_pause[u])
                `uvm_fatal("PAUSE_BREACH", $sformatf("Die 0 dispatched paused user %0d!", u))
        end
        for (int h = 0; h < 3; h++) begin
            if (c2c_v[h] && c2c_r_gated[h]) c2c_transfers[h]++;
            if (c2c_v[h] && !c2c_r_gated[h]) c2c_stalls[h]++;
        end
        if (d3_sampled) begin
            vec_t e;
            if (exp_q[d3_owner].size() == 0)
                `uvm_fatal("UNEXP_RET", $sformatf("Unexpected retire owner=%0d pos=%0d tok=%h ded=%b", d3_owner, d3_pos, d3_result, d3_ded))
            e = exp_q[d3_owner].pop_front();
            if (int'(d3_pos) !== e.pos || d3_ded !== e.exp_ded || d3_result !== e.exp_tok)
                `uvm_fatal("GOLDEN_MISMATCH", $sformatf(
                    "phase=%0d owner=%0d got=(pos=%0d,ded=%b,tok=%h) exp=(pos=%0d,ded=%b,tok=%h)",
                    e.phase, d3_owner, d3_pos, d3_ded, d3_result, e.pos, e.exp_ded, e.exp_tok))
            ret_cnt++;
            pending_reads++;
            if (d3_ded) ded_cnt++;
            if (ret_cnt % 200 == 0)
                $display("PROGRESS ret_cnt=%0d cyc=%0d owner=%0d pos=%0d", ret_cnt, cyc, d3_owner, d3_pos);
        end
        if (d3_ar && d3_arready) pending_reads--;
    end

    always @(negedge clk) begin
        if (!rst_n) begin
            d3_ar       = 1'b0;
            c2c_bp_mask = 3'b111;
        end else begin
            d3_ar          = (pending_reads > 0);
            c2c_bp_mask[0] = (cyc % 29 >= 2);
            c2c_bp_mask[1] = (cyc % 31 >= 2);
            c2c_bp_mask[2] = (cyc % 37 >= 2);
        end
    end

    task automatic enqueue_vec(input vec_t v);
        exp_q[v.user].push_back(v);
        usr_ids[v.user*20 +: 20] = v.tid;
        while (1) begin
            usr_valid = (64'd1 << v.user);
            @(posedge clk);
            if (d0_ready[v.user]) begin
                @(negedge clk);
                break;
            end
            @(negedge clk);
        end
        usr_valid = '0;
    endtask

    task automatic drain_all(input int target_ret);
        int guard = 0;
        while ((ret_cnt < target_ret || |die_busy || pending_reads > 0) && guard < 2000000) begin
            @(negedge clk);
            guard++;
        end
        if (ret_cnt != target_ret)
            `uvm_fatal("DRAIN_TIMEOUT", $sformatf("ret_cnt=%0d target=%0d die_busy=%b", ret_cnt, target_ret, die_busy))
    endtask

    initial begin
        string vpath;
        int fd, nvec, rc;
        int p_idx, expected_total;
        logic [71:0] orig_sec_word, orig_ded_word;
        int sec_before, sec_after;

        if (!$value$plusargs("VECTORS=%s", vpath)) vpath = "depth1024.hex";
        fd = $fopen(vpath, "r");
        if (fd == 0) `uvm_fatal("VEC_OPEN", $sformatf("Cannot open %s", vpath))
        rc = $fscanf(fd, "%d\n", nvec);
        for (int i = 0; i < nvec; i++) begin
            vec_t v;
            int ph, us, po, de, fa;
            logic [19:0] ti, et;
            rc = $fscanf(fd, "%d %d %d %h %h %d %d\n", ph, us, po, ti, et, de, fa);
            if (rc != 7) `uvm_fatal("VEC_PARSE", $sformatf("Bad line %0d", i))
            v.phase = ph; v.user = us; v.pos = po; v.tid = ti; v.exp_tok = et; v.exp_ded = de[0]; v.fault = fa;
            all_vecs.push_back(v);
        end
        $fclose(fd);

        rst_n = 0; usr_valid = '0; usr_pause = '0; usr_ids = '0;
        cfg_we = 0; cfg_kv_clear = 0; cfg_slot = '0;
        repeat (6) @(negedge clk);
        rst_n = 1;
        repeat (6) @(negedge clk);

        p_idx = 0; expected_total = 0;

        // --- PHASE 1: All 64 users at pos=0 with dynamic pause/resume ---
        usr_pause = 64'hAAAA_AAAA_AAAA_AAAA; // Pause odd users first
        for (int i = 0; i < 64; i++) begin
            if (all_vecs[i].user % 2 == 0) begin enqueue_vec(all_vecs[i]); expected_total++; end
        end
        repeat (30) @(negedge clk);
        usr_pause = 64'd0; // Resume odd users!
        for (int i = 0; i < 64; i++) begin
            if (all_vecs[i].user % 2 == 1) begin enqueue_vec(all_vecs[i]); expected_total++; end
        end
        p_idx = 64;
        drain_all(expected_total);
        $display("PHASE 1 PASS: all 64 users pos=0 matched Python golden bit-for-bit! cyc=%0d", cyc);

        // --- PHASE 2: LIVE sequential User 63 pos=1..1025 (1026 live pos, crosses 1023->sink 4) + User 62/0 ---
        while (p_idx < nvec && all_vecs[p_idx].phase == 2) begin
            enqueue_vec(all_vecs[p_idx]);
            expected_total++;
            p_idx++;
        end
        drain_all(expected_total);

        // Inspect hardware KV ring state across ALL 4 dies (Layer 0, 8, 16, 24, 31)
        if (u_die0.gen_layer_tiles[0].u_layer_tile.u_kv_cache_mgr.slot_length_q[63] !== 11'd1024 ||
            u_die0.gen_layer_tiles[0].u_layer_tile.u_kv_cache_mgr.write_pos_q[63]   !== 10'd6    ||
            u_die1.gen_layer_tiles[0].u_layer_tile.u_kv_cache_mgr.slot_length_q[63] !== 11'd1024 ||
            u_die2.gen_layer_tiles[7].u_layer_tile.u_kv_cache_mgr.write_pos_q[63]   !== 10'd6    ||
            u_die3.gen_layer_tiles[7].u_layer_tile.u_kv_cache_mgr.slot_length_q[63] !== 11'd1024 ||
            u_die3.gen_layer_tiles[7].u_layer_tile.u_kv_cache_mgr.write_pos_q[63]   !== 10'd6)
            `uvm_fatal("RING_WRAP_FAIL", "User 63 did not reach length=1024 & wrapped write_pos=6 across all 4 dies!")

        // Verify physical max SRAM row 65,535 was actually written (no X) in Die 2 Layer 23 & Die 3 Layer 31
        if (^u_die2.gen_layer_tiles[7].u_layer_tile.u_sram_macro.u_key_bank.words[MAX_ROW] === 1'bx ||
            ^u_die3.gen_layer_tiles[7].u_layer_tile.u_sram_macro.u_key_bank.words[MAX_ROW] === 1'bx)
            `uvm_fatal("MAX_ROW_X", "Physical SRAM row 65,535 is X after live 1026-pos execution!")
        $display("PHASE 2 PASS: LIVE 1026-pos User 63 (row 65535 + sink wrap 1023->4->5->6) + User 62/0 bit-exact! ret=%0d cyc=%0d", ret_cnt, cyc);

        // --- PHASE 3A: Single-Bit SEC at Physical Row 65,535 in Die 3 Layer 31 ---
        sec_before    = u_die3.perf_ecc_sec_cnt;
        orig_sec_word = u_die3.gen_layer_tiles[7].u_layer_tile.u_sram_macro.u_key_bank.words[MAX_ROW];
        force u_die3.gen_layer_tiles[7].u_layer_tile.u_sram_macro.u_key_bank.words[MAX_ROW] = orig_sec_word ^ 72'd1;
        enqueue_vec(all_vecs[p_idx]); expected_total++; p_idx++;
        drain_all(expected_total);
        release u_die3.gen_layer_tiles[7].u_layer_tile.u_sram_macro.u_key_bank.words[MAX_ROW];
        sec_after = u_die3.perf_ecc_sec_cnt;
        if (sec_after <= sec_before)
            `uvm_fatal("ROW65535_SEC_MISS", $sformatf("Expected Die 3 ECC SEC count to increment at row 65535 (before=%0d after=%0d)", sec_before, sec_after))
        $display("PHASE 3A PASS: Single-bit SEC at physical SRAM row 65,535 silently corrected (sec=%0d->%0d) & bit-exact!", sec_before, sec_after);

        // --- PHASE 3B: Cross-Die Double-Bit DED at Physical Row 65,535 in Die 2 Layer 23 ---
        orig_ded_word = u_die2.gen_layer_tiles[7].u_layer_tile.u_sram_macro.u_key_bank.words[MAX_ROW];
        force u_die2.gen_layer_tiles[7].u_layer_tile.u_sram_macro.u_key_bank.words[MAX_ROW] = orig_ded_word ^ 72'd3;
        while (p_idx < nvec && all_vecs[p_idx].phase == 4) begin
            enqueue_vec(all_vecs[p_idx]); expected_total++; p_idx++;
        end
        drain_all(expected_total);
        release u_die2.gen_layer_tiles[7].u_layer_tile.u_sram_macro.u_key_bank.words[MAX_ROW];
        if (ded_cnt != 1)
            `uvm_fatal("ROW65535_DED_MISS", $sformatf("Expected ded_cnt=1 at row 65535, got %0d", ded_cnt))
        $display("PHASE 3B PASS: Cross-die DED at physical row 65,535 retired cleanly (ded=1, tok=0) while adjacent User 62 passed!");

        // --- PHASE 3C: 4-Die Broadcast Slot Clear of Slot 63 from Full 1024 Depth -> 0 & Recovery ---
        cfg_we = 1'b1; cfg_kv_clear = 1'b1; cfg_slot = 6'd63;
        @(negedge clk);
        cfg_we = 1'b0; cfg_kv_clear = 1'b0;
        while (|die_clear_busy) @(negedge clk);
        repeat (4) @(negedge clk);
        if (u_die0.gen_layer_tiles[0].u_layer_tile.u_kv_cache_mgr.slot_length_q[63] !== 11'd0 ||
            u_die3.gen_layer_tiles[7].u_layer_tile.u_kv_cache_mgr.slot_length_q[63] !== 11'd0 ||
            u_die3.gen_layer_tiles[7].u_layer_tile.u_kv_cache_mgr.slot_length_q[62] !== 11'd7)
            `uvm_fatal("CLEAR_FULL_FAIL", "4-die full-depth slot clear did not zero Slot 63 cleanly or disturbed Slot 62!")
        while (p_idx < nvec && all_vecs[p_idx].phase == 5) begin
            enqueue_vec(all_vecs[p_idx]); expected_total++; p_idx++;
        end
        drain_all(expected_total);
        if (ded_cnt != 1)
            `uvm_fatal("POST_CLEAR_DED", "Spurious DED after full-depth 4-die slot clear!")

        $display("MULTIDIE4X8_DEPTH1024_PASS total_retires=%0d ded=%0d sec=%0d c2c_xfers=(%0d,%0d,%0d) c2c_stalls=(%0d,%0d,%0d) cyc=%0d",
                 ret_cnt, ded_cnt, sec_after, c2c_transfers[0], c2c_transfers[1], c2c_transfers[2],
                 c2c_stalls[0], c2c_stalls[1], c2c_stalls[2], cyc);
        vif.finished = 1'b1;
    end
endmodule
