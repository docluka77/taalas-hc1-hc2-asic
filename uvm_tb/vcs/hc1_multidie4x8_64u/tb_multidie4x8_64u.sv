`timescale 1ns/1ps
`include "uvm_macros.svh"
import uvm_pkg::*;

interface multidie_if;
    bit finished;
endinterface

class hc1_multidie4x8_64u_test extends uvm_test;
    `uvm_component_utils(hc1_multidie4x8_64u_test)
    virtual multidie_if vif;
    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction
    task run_phase(uvm_phase phase);
        phase.raise_objection(this);
        if (!uvm_config_db#(virtual multidie_if)::get(this, "", "vif", vif))
            `uvm_fatal("CFG", "missing multidie_if")
        wait (vif.finished);
        `uvm_info("NEW_UVM_PASS",
            "4-Die x 8-Layer (32-Layer) C2C Cascade matches Monolithic 32-Layer Reticle bit-for-bit across 64 users + pause/resume + mid-die KV ECC DED retirement + multi-die slot clear",
            UVM_NONE)
        phase.drop_objection(this);
    endtask
endclass

module tb_hc1_multidie4x8_64u;
    localparam int N = 64;
    localparam int W = 6;
    localparam int DEPTH = 1024;

    bit clk, rst_n;
    always #5 clk = ~clk;

    // Shared 64-user stimulus driving BOTH 4-Die C2C Cascade AND Monolithic 32-Layer Reference Reticle!
    logic [N-1:0]      usr_valid, usr_pause;
    logic [20*N-1:0]   usr_ids;
    logic              cfg_we, cfg_kv_clear;
    logic [W-1:0]      cfg_slot;

    // Inter-die C2C links (Die 0->1, 1->2, 2->3) with live backpressure injection!
    logic [2:0]        c2c_v, c2c_r, c2c_r_gated, c2c_bp_mask;
    logic [127:0]      c2c_flit [0:2];
    logic [11:0]       c2c_pos  [0:2];
    logic [3:0]        die_clear_busy, die_busy;

    logic [N-1:0]      d0_ready;
    logic              d3_sampled, d3_ded, d3_ar, d3_arready, d3_rvalid;
    logic [W-1:0]      d3_owner;
    logic [11:0]       d3_pos;
    logic [19:0]       d3_result;
    logic [31:0]       d3_rd;

    assign c2c_r_gated = c2c_r & c2c_bp_mask;

    // --- DIE 0: Layers 0..7 (Host 64-User Ingress + Embedding ROM -> C2C TX) ---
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

    // --- DIE 1: Layers 8..15 (C2C RX -> C2C TX) ---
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

    // --- DIE 2: Layers 16..23 (C2C RX -> C2C TX) ---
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

    // --- DIE 3: Layers 24..31 (C2C RX -> Final RMSNorm + ArgMax + DED Retirement + Host FIFO) ---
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

    // --- Monolithic 32-Layer Golden Reference Reticle (driven with identical accepted tokens!) ---
    logic [N-1:0]  ref_valid, ref_ready;
    logic [20*N-1:0] ref_ids;
    logic          ref_sampled, ref_ded, ref_ar, ref_arready, ref_rvalid;
    logic [W-1:0]  ref_owner;
    logic [11:0]   ref_pos;
    logic [19:0]   ref_result;
    logic [31:0]   ref_rd;

    taalas_hc1_32layer_reticle_top #(
        .NUM_LAYERS_PARAM(32), .LAYER_BASE(0), .NUM_USERS(N), .QUEUED_USERS(1),
        .KV_CONTEXT_DEPTH(DEPTH), .KV_ECC_PIPELINE(1), .LEGACY_EMBED8(1),
        .C2C_RX_EN(1'b0), .C2C_TX_EN(1'b0)
    ) u_mono_ref (
        .clk(clk), .rst_n(rst_n),
        .s_axi_awaddr('0), .s_axi_awvalid(1'b0), .s_axi_wdata('0), .s_axi_wstrb('0),
        .s_axi_wvalid(1'b0), .s_axi_bready(1'b1),
        .s_axi_araddr(16'h24), .s_axi_arvalid(ref_ar), .s_axi_arready(ref_arready),
        .s_axi_rvalid(ref_rvalid), .s_axi_rdata(ref_rd), .s_axi_rready(1'b1),
        .usr_cfg_we_i(cfg_we), .usr_cfg_slot_i(cfg_slot), .usr_cfg_lora_rank_i('0),
        .usr_cfg_lora_alpha_i('0), .usr_cfg_hc2_mode_i(1'b0), .usr_cfg_kv_clear_i(cfg_kv_clear),
        .usr_req_valid_i(ref_valid), .usr_req_ready_o(ref_ready),
        .usr_req_tok_id_i(ref_ids), .usr_pause_i(usr_pause), .inter_token_cooldown_i('0),
        .c2c_ext_en_i(1'b0), .c2c_rx_valid_i(1'b0), .c2c_rx_flit_i('0), .c2c_rx_tok_pos_i('0),
        .c2c_tx_ready_i(1'b1),
        .token_sampled_pulse_o(ref_sampled), .sampled_ecc_ded_o(ref_ded),
        .last_sampled_token_o(ref_result), .sampled_user_slot_o(ref_owner),
        .sampled_user_tok_pos_o(ref_pos)
    );

    multidie_if vif();
    initial begin
        uvm_config_db#(virtual multidie_if)::set(null, "*", "vif", vif);
        run_test();
    end

    // Per-(owner,pos) scoreboard comparing 4-Die C2C Cascade vs Monolithic 32-Layer Reticle!
    typedef struct packed { logic [19:0] tok; logic ded; bit seen; } slot_ret_t;
    slot_ret_t mono_tbl [0:N-1][0:15];
    slot_ret_t casc_tbl [0:N-1][0:15];
    int casc_cnt, mono_cnt;
    int cyc, c2c_transfers[3], c2c_stalls[3], matched_retires, ded_retires;
    int d3_pending_reads, ref_pending_reads;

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
            casc_tbl[d3_owner][d3_pos[3:0]] = '{tok: d3_result, ded: d3_ded, seen: 1'b1};
            casc_cnt++;
            d3_pending_reads++;
            if (d3_ded) ded_retires++;
        end
        if (ref_sampled) begin
            mono_tbl[ref_owner][ref_pos[3:0]] = '{tok: ref_result, ded: ref_ded, seen: 1'b1};
            mono_cnt++;
            ref_pending_reads++;
        end
        if (d3_ar && d3_arready) d3_pending_reads--;
        if (ref_ar && ref_arready) ref_pending_reads--;
    end

    always @(negedge clk) begin
        if (!rst_n) begin
            d3_ar       = 1'b0;
            ref_ar      = 1'b0;
            c2c_bp_mask = 3'b111;
        end else begin
            d3_ar  = (d3_pending_reads > 0);
            ref_ar = (ref_pending_reads > 0);
            // Periodic inter-die C2C backpressure on all 3 die-to-die links
            c2c_bp_mask[0] = (cyc % 19 >= 3);
            c2c_bp_mask[1] = (cyc % 23 >= 4);
            c2c_bp_mask[2] = (cyc % 29 >= 5);
        end
    end

    task automatic enqueue_user(input int u, input logic [19:0] tok_id);
        bit d0_done, ref_done;
        d0_done  = 1'b0;
        ref_done = 1'b0;
        usr_ids[u*20 +: 20] = tok_id;
        ref_ids[u*20 +: 20] = tok_id;
        while (!d0_done || !ref_done) begin
            usr_valid = d0_done  ? '0 : (64'd1 << u);
            ref_valid = ref_done ? '0 : (64'd1 << u);
            @(posedge clk);
            if (!d0_done  && d0_ready[u])  d0_done  = 1'b1;
            if (!ref_done && ref_ready[u]) ref_done = 1'b1;
            @(negedge clk);
        end
        usr_valid = '0;
        ref_valid = '0;
    endtask

    task automatic drain_and_compare(input int target_total);
        int guard = 0;
        while ((casc_cnt < target_total || mono_cnt < target_total) && guard < 250000) begin
            @(negedge clk);
            guard++;
        end
        if (casc_cnt != target_total || mono_cnt != target_total)
            `uvm_fatal("TIMEOUT", $sformatf("cascade=%0d mono=%0d target=%0d", casc_cnt, mono_cnt, target_total))
        while (|die_busy || u_mono_ref.chip_busy_o || d3_pending_reads > 0 || ref_pending_reads > 0) @(negedge clk);
        for (int u = 0; u < N; u++) begin
            for (int p = 0; p < 16; p++) begin
                if (casc_tbl[u][p].seen !== mono_tbl[u][p].seen)
                    `uvm_fatal("SEEN_MISMATCH", $sformatf("u=%0d p=%0d casc=%b mono=%b", u, p, casc_tbl[u][p].seen, mono_tbl[u][p].seen))
                if (casc_tbl[u][p].seen) begin
                    if (casc_tbl[u][p] !== mono_tbl[u][p])
                        `uvm_fatal("CASCADE_VS_MONO", $sformatf("u=%0d p=%0d 4-die=(t=%h,ded=%b) != mono=(t=%h,ded=%b)",
                            u, p, casc_tbl[u][p].tok, casc_tbl[u][p].ded, mono_tbl[u][p].tok, mono_tbl[u][p].ded))
                    casc_tbl[u][p].seen = 1'b0;
                    mono_tbl[u][p].seen = 1'b0;
                    matched_retires++;
                end
            end
        end
    endtask

    initial begin
        rst_n = 0; usr_valid = '0; ref_valid = '0; usr_pause = '0;
        usr_ids = '0; ref_ids = '0; cfg_we = 0; cfg_kv_clear = 0; cfg_slot = '0;
        repeat (6) @(negedge clk);
        rst_n = 1;
        repeat (6) @(negedge clk);

        // =====================================================================
        // PHASE 1: ALL 64 Users x 3 Positions = 192 Tokens across 4 Physical Dies
        //          with Dynamic Pause/Resume + Live Inter-Die C2C Backpressure!
        //          Bit-Exact Comparison against Monolithic 32-Layer Reticle!
        // =====================================================================
        for (int p = 0; p < 3; p++) begin
            // Dynamically pause half the users during first half of round, then flip!
            usr_pause = (p == 1) ? 64'h5555_5555_5555_5555 : 64'd0;
            for (int u = 0; u < N; u++) begin
                if (p == 1 && (u % 2 == 0)) continue;
                enqueue_user(u, 20'((u * 13 + p * 41 + 7) & 20'hFF));
            end
            if (p == 1) begin
                repeat (40) @(negedge clk);
                usr_pause = 64'd0; // Resume paused even users!
                for (int u = 0; u < N; u += 2) begin
                    enqueue_user(u, 20'((u * 13 + p * 41 + 7) & 20'hFF));
                end
            end
        end
        drain_and_compare(192);
        $display("PHASE 1 PASS: 192/192 tokens across 64 users x 4 dies matched monolithic 32-layer reticle bit-for-bit! c2c_stalls=(%0d,%0d,%0d)",
                 c2c_stalls[0], c2c_stalls[1], c2c_stalls[2]);

        // =====================================================================
        // PHASE 2: Inject Uncorrectable Double-Bit Error (DED) INSIDE DIE 2
        //          (Layer 19, Slot 37, Row 0) -> Verify FLIT_KV_DED Propagates
        //          from Die 2 -> C2C Link 2 -> Die 3 -> Host Faulty Retirement,
        //          while Healthy Slot 38 Continues Cleanly -> Multi-Die Slot Clear!
        // =====================================================================
        // Flip 2 data bits in Die 2 Layer 19 (local tile 3) Key SRAM at row 37*1024 + 0!
        // Use force/release to satisfy SV always_ff single-driver rules (matching tb_kv_ded.sv).
        begin
            logic [71:0] bad_d2_word, bad_mr_word;
            bad_d2_word = u_die2.gen_layer_tiles[3].u_layer_tile.u_sram_macro.u_key_bank.words[37*DEPTH + 0] ^ 72'd3;
            bad_mr_word = u_mono_ref.gen_layer_tiles[19].u_layer_tile.u_sram_macro.u_key_bank.words[37*DEPTH + 0] ^ 72'd3;
            force u_die2.gen_layer_tiles[3].u_layer_tile.u_sram_macro.u_key_bank.words[37*DEPTH + 0] = bad_d2_word;
            force u_mono_ref.gen_layer_tiles[19].u_layer_tile.u_sram_macro.u_key_bank.words[37*DEPTH + 0] = bad_mr_word;

            enqueue_user(37, 20'h0005A); // Faulty user -> MUST retire with ded=1, tok=0 on Die 3!
            enqueue_user(38, 20'h000A5); // Healthy peer -> MUST retire cleanly with ded=0 matching mono!
            drain_and_compare(194);
            if (ded_retires != 1)
                `uvm_fatal("MID_DIE_DED", $sformatf("Expected 1 cross-die DED retirement, got %0d", ded_retires))

            release u_die2.gen_layer_tiles[3].u_layer_tile.u_sram_macro.u_key_bank.words[37*DEPTH + 0];
            release u_mono_ref.gen_layer_tiles[19].u_layer_tile.u_sram_macro.u_key_bank.words[37*DEPTH + 0];
        end

        // Broadcast Multi-Die Slot Clear for Slot 37 across ALL 4 dies (and mono ref)
        cfg_we = 1'b1; cfg_kv_clear = 1'b1; cfg_slot = 6'd37;
        @(negedge clk);
        cfg_we = 1'b0; cfg_kv_clear = 1'b0;
        while (|die_clear_busy || u_mono_ref.kv_clear_busy_o) @(negedge clk);
        repeat (4) @(negedge clk);

        // Reuse cleared Slot 37 at pos 0 and continue healthy Slot 38 at pos 4!
        enqueue_user(37, 20'h00033);
        enqueue_user(38, 20'h00077);
        drain_and_compare(196);
        if (ded_retires != 1)
            `uvm_fatal("CLEAR_RECOVER", "Slot 37 suffered spurious DED after multi-die slot clear!")

        $display("MULTIDIE4X8_64U_PASS dies=4 layers=32 users=64 matched_retires=%0d ded_retires=%0d c2c_xfers=(%0d,%0d,%0d)",
                 matched_retires, ded_retires, c2c_transfers[0], c2c_transfers[1], c2c_transfers[2]);
        vif.finished = 1'b1;
    end
endmodule
