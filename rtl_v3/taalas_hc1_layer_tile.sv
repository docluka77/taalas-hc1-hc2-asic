`timescale 1ns / 1ps
/* verilator lint_off PINCONNECTEMPTY */
/* verilator lint_off UNUSED */
/* verilator lint_off SYNCASYNCNET */
// =============================================================================
// Module:      taalas_hc1_layer_tile (M14)
// Project:     Taalas HC1/HC2 Hardwired LLM Inference ASIC
// Description: Complete Hardwired Llama-3.1 Transformer Decoder Layer Tile
//              Integrating the Full Spatial Token-Pipe Datapath:
//              1. Input/Output Wormhole Token-Pipe NoC Router (M12)
//              2. Pre-Attention & Post-Attention Newton-Raphson RMSNorm (M10)
//              3. Two-Mask Via-Programmable Weight ROM Macro (M1)
//              4. Multiplierless 3b/6b CSD MAC Array (M2) + HC2 MXFP4 Lane (M3)
//              5. Group Dequantizer & Zero-Stall LoRA Fusion Unit (M4 + M7)
//              6. Llama-3.1 Frequency-Scaled RoPE Complex Rotator (M8)
//              7. 16-Bank SECDED 6T SRAM Macro + GQA 4:1 KV-Cache Manager (M5+M6)
//              8. Streaming Single-Pass Online Softmax Flash-Decode Engine (M9)
//              9. Fused SwiGLU FFN Pipe (Gate/Up/SiLU/Down) + Residuals (M11)
// =============================================================================

module taalas_hc1_layer_tile #(
    parameter int TILE_ID        = 0,
    parameter int FLIT_WIDTH     = 128,
    parameter int HIDDEN_DIM     = 16,
    parameter int HEAD_DIM       = 16,
    parameter int GQA_RATIO      = 4,
    parameter bit HC2_MXFP4_MODE = 1'b0,
    parameter int KV_CONTEXT_DEPTH = 32,
    parameter bit MANAGED_INPUT = 1'b0,
    parameter bit INTERLEAVE = 1'b0,
    parameter int MAX_USERS = 8,
    parameter bit KV_ECC_PIPELINE = 1'b0
) (
    input  logic                    clk,
    input  logic                    rst_n,

    // Power/Clock-Gating & Global Mode Configuration
    input  logic                    tile_cg_en_i,
    input  logic                    rom_sleep_en_i,
    input  logic                    hc2_mxfp4_mode_i,
    input  logic                    zero_skip_en_i,
    input  logic                    lora_en_i,
    input  logic [7:0]              lora_rank_i,
    input  logic signed [15:0]      lora_alpha_q8_8_i,
    input  logic                    ntk_rope_en_i,
    input  logic                    bcast_en_i,
    input  logic [$clog2(MAX_USERS)-1:0]              slot_id_i,
    input  logic [11:0]             token_pos_i,
    input  logic                    kv_clear_slot_i,

    // Host LoRA SRAM DMA Write Broadcast Port
    input  logic                    dma_sram_we_i,
    input  logic [7:0]              dma_sram_layer_i,
    input  logic [11:0]             dma_sram_row_i,
    input  logic [63:0]             dma_sram_wdata_i,

    // Upstream Token-Pipe NoC Link (from Tile i-1 or Host Embedding)
    input  logic                    noc_in_valid_i,
    output logic                    noc_in_ready_o,
    input  logic [FLIT_WIDTH-1:0]   noc_in_flit_i,
    output logic                    noc_up_credit_ret_o,

    // Downstream Token-Pipe NoC Link (to Tile i+1 or LM-Head)
    output logic                    noc_out_valid_o,
    input  logic                    noc_out_ready_i,
    output logic [FLIT_WIDTH-1:0]   noc_out_flit_o,
    input  logic                    noc_dn_credit_ret_i,

    // Tile Status & Hardware Performance Telemetry Outputs
    output logic                    tile_busy_o,
    output logic                    tile_done_pulse_o,
    output logic [3:0]              tile_fsm_state_o,
    output logic [255:0]            layer_out_vec_o,
    output logic [15:0]             rom_reads_inc_o,
    output logic [7:0]              sram_conflict_inc_o,
    output logic                    ecc_sec_pulse_o,
    output logic                    ecc_ded_pulse_o,
    output logic [15:0]             zero_skip_inc_o,
    output logic                    noc_stall_pulse_o
);

    // -------------------------------------------------------------------------
    // 1. Master Layer Tile Sequencer FSM (Section 6.3 of Microarch Spec)
    // -------------------------------------------------------------------------
    typedef enum logic [3:0] {
        TILE_IDLE           = 4'd0,
        TILE_PRE_ATTN_NORM  = 4'd1,
        TILE_QKV_PROJ       = 4'd2,
        TILE_ROPE_KV_APPEND = 4'd3,
        TILE_FLASH_DECODE   = 4'd4,
        TILE_O_PROJ_RES1    = 4'd5,
        TILE_PRE_FFN_NORM   = 4'd6,
        TILE_SWIGLU_FFN     = 4'd7,
        TILE_NOC_EGRESS     = 4'd8
    } tile_state_e;

    localparam logic [3:0] FLIT_KV_DED = 4'b1001;
    tile_state_e state_q, state_d;
    logic [3:0]  step_cnt_q;
    logic        eff_hc2_mode;
    logic        local_dma_hit;

    assign eff_hc2_mode  = HC2_MXFP4_MODE || hc2_mxfp4_mode_i;
    assign local_dma_hit = dma_sram_we_i && (dma_sram_layer_i == 8'(TILE_ID));
    // -------------------------------------------------------------------------
    // 2. Internal Datapath Activation & Residual Registers (16 x Q8.8 = 256b)
    // -------------------------------------------------------------------------
    logic [255:0]           res1_buf_q;
    logic [255:0]           norm1_vec_q;
    logic [255:0]           qkv_vec_q;
    logic [255:0]           rope_vec_q;
    logic [255:0]           attn_vec_q;
    logic [255:0]           res2_buf_q;
    logic [255:0]           norm2_vec_q;
    logic [255:0]           final_vec_q;
    logic [31:0]            rx_hdr_q;
    logic                   token_ded_q, reject_input;
    logic [MAX_USERS-1:0]   quarantined_slots_q;

    // -------------------------------------------------------------------------
    // 3. Sub-Module M12: Credit-Based Wormhole Token-Pipe NoC Router
    // -------------------------------------------------------------------------
    logic                   noc_loc_rx_valid, noc_loc_rx_ready;
    logic [FLIT_WIDTH-1:0]  noc_loc_rx_flit;
    logic                   noc_loc_tx_valid, noc_loc_tx_ready;
    logic [FLIT_WIDTH-1:0]  noc_loc_tx_flit;
    logic [3:0]             noc_avail_cred, noc_inflight;
    logic [1:0]             noc_skid_occ;
    logic [3:0]             noc_fifo_occ;
    logic [31:0]            noc_rx_cnt, noc_tx_cnt, noc_stall_cnt;
    logic                   noc_crc_err;

    logic router_ready, admit;
    logic kv_valid, kv_last, kv_raw_valid, kv_raw_last;
    logic preview_start, preview_pending_q, preview_done_q, preview_hit;
    logic [2:0] tail_q;
    logic have_owner_q;
    logic [FLIT_WIDTH-1:0] preview_flit_q;

    // A managed link holds the next flit under backpressure. Keep the
    // current owner until its egress transfer, while allowing a read-only
    // preview of the next user's payload. The router still arbitrates all
    // actual transfers and standalone tiles retain their original ingress.
    assign admit = !MANAGED_INPUT || !tile_busy_o;
    assign noc_in_ready_o = admit && router_ready;
    assign noc_loc_tx_valid = (state_q == TILE_NOC_EGRESS);

    // Format egress flit with destination = next tile (TILE_ID + 1)
    logic [23:0] tx_hdr_base;
    logic [7:0]  tx_hdr_crc8;
    assign tx_hdr_base = {token_ded_q ? FLIT_KV_DED : rx_hdr_q[31:28], rx_hdr_q[27:26],
                          6'(TILE_ID), 6'(TILE_ID + 1), 6'(slot_id_i)};
    assign tx_hdr_crc8 = tx_hdr_base[7:0] ^ tx_hdr_base[15:8] ^ tx_hdr_base[23:16] ^ 8'h5A;
    assign noc_loc_tx_flit = {tx_hdr_base, tx_hdr_crc8, layer_out_vec_o[FLIT_WIDTH-33:0]};
    // Quarantine this history until the host clears the slot. Treat a DED
    // flit as a retirement message even when it arrived from another die.
    assign reject_input = noc_loc_rx_flit[FLIT_WIDTH-1 -: 4] == FLIT_KV_DED ||
                          quarantined_slots_q[slot_id_i];

    taalas_token_pipe_noc_router #(
        .FLIT_WIDTH  (FLIT_WIDTH),
        .FIFO_DEPTH  (8),
        .MAX_CREDITS (8),
        .TILE_ID     (TILE_ID)
    ) u_noc_router (
        .clk                     (clk),
        .rst_n                   (rst_n),
        .bcast_en_i              (bcast_en_i),
        .c2c_en_i                (1'b0),
        .in_valid_i              (noc_in_valid_i && admit),
        .in_ready_o              (router_ready),
        .in_flit_i               (noc_in_flit_i),
        .upstream_credit_ret_o   (noc_up_credit_ret_o),
        .local_tx_valid_i        (noc_loc_tx_valid),
        .local_tx_ready_o        (noc_loc_tx_ready),
        .local_tx_flit_i         (noc_loc_tx_flit),
        .local_rx_valid_o        (noc_loc_rx_valid),
        .local_rx_ready_i        (noc_loc_rx_ready),
        .local_rx_flit_o         (noc_loc_rx_flit),
        .out_valid_o             (noc_out_valid_o),
        .out_ready_i             (noc_out_ready_i),
        .out_flit_o              (noc_out_flit_o),
        .downstream_credit_ret_i (noc_dn_credit_ret_i),
        .c2c_tx_valid_o          (),
        .c2c_tx_ready_i          (1'b1),
        .c2c_tx_flit_o           (),
        .c2c_rx_valid_i          (1'b0),
        .c2c_rx_ready_o          (),
        .c2c_rx_flit_i           ('0),
        .avail_credits_o         (noc_avail_cred),
        .inflight_flits_o        (noc_inflight),
        .skid_occupancy_o        (noc_skid_occ),
        .fifo_occupancy_o        (noc_fifo_occ),
        .flits_rx_cnt_o          (noc_rx_cnt),
        .flits_tx_cnt_o          (noc_tx_cnt),
        .stall_cycles_cnt_o      (noc_stall_cnt),
        .crc_err_o               (noc_crc_err)
    );

    // -------------------------------------------------------------------------
    // 4. Sub-Module M10 (1): Pre-Attention RMSNorm Engine
    // -------------------------------------------------------------------------
    logic         norm1_start, norm1_busy, norm1_out_valid, norm1_out_last, norm1_done;
    logic [255:0] norm1_y_vec;
    logic [31:0]  norm1_var_eps;
    logic [15:0]  norm1_inv_rms;
    logic [2:0]   norm1_fsm;

    // The first RMSNorm engine is free once this token enters attention.
    // Start on the next user's held link during final normalization or the
    // subsequent projection/FFN. A late arrival may start on link admission.
    logic [255:0] norm1_input;
    assign preview_start = MANAGED_INPUT && INTERLEAVE && have_owner_q &&
        !tile_cg_en_i && !bcast_en_i && !preview_pending_q && !norm1_busy &&
        noc_in_valid_i && (noc_in_flit_i[FLIT_WIDTH-1 -: 4] != FLIT_KV_DED) &&
        (noc_in_flit_i[FLIT_WIDTH-13 -: 6] == 6'(TILE_ID)) &&
        (noc_in_flit_i[FLIT_WIDTH-19 -: 6] != rx_hdr_q[13:8]) &&
        (tail_q[2] || !tile_busy_o);
    assign noc_loc_rx_ready = (state_q == TILE_IDLE) && !tile_cg_en_i &&
        (!preview_pending_q || preview_done_q || norm1_done);
    assign preview_hit = preview_pending_q && (preview_flit_q == noc_loc_rx_flit);
    assign norm1_start = preview_start ||
        ((state_q == TILE_PRE_ATTN_NORM) && (step_cnt_q == 4'd0));
    assign norm1_input = preview_start ? 256'(noc_in_flit_i[FLIT_WIDTH-33:0]) :
                         preview_pending_q ? 256'(preview_flit_q[FLIT_WIDTH-33:0]) : res1_buf_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            preview_pending_q <= 1'b0;
            preview_done_q <= 1'b0;
            have_owner_q <= 1'b0;
            tail_q <= '0;
        end else begin
            // Reserve the next user's eight RMSNorm cycles for t+3..t+10.
            // Keep the window open for a late upstream arrival.
            // Stop looking ahead once the selected flit enters the router.
            // Its successor may already be visible before local delivery.
            if (noc_in_valid_i && noc_in_ready_o) tail_q <= '0;
            else if (kv_valid && kv_last) tail_q <= 3'b001;
            else tail_q <= {tail_q[2] | tail_q[1], tail_q[0], 1'b0};
            if (preview_start) begin
                preview_flit_q <= noc_in_flit_i;
                preview_pending_q <= 1'b1;
                preview_done_q <= 1'b0;
            end
            if (preview_pending_q && norm1_done) preview_done_q <= 1'b1;
            if (noc_loc_rx_valid && noc_loc_rx_ready) begin
                have_owner_q <= 1'b1;
                tail_q <= '0;
                preview_pending_q <= 1'b0;
                preview_done_q <= 1'b0;
            end
        end
    end

    taalas_rmsnorm_engine #(
        .HIDDEN_DIM  (32),
        .VEC_W       (16),
        .DATA_W      (16),
        .EPS_DEFAULT (4)
    ) u_pre_attn_norm (
        .clk            (clk),
        .rst_n          (rst_n),
        .start_i        (norm1_start),
        .in_valid_i     (1'b1),
        .x_vec_i        (norm1_input),
        .eps_q16_i      (16'd4),
        .ext_gamma_en_i (1'b0),
        .gamma_vec_i    ('0),
        .busy_o         (norm1_busy),
        .out_valid_o    (norm1_out_valid),
        .out_last_o     (norm1_out_last),
        .done_o         (norm1_done),
        .y_vec_o        (norm1_y_vec),
        .var_eps_o      (norm1_var_eps),
        .inv_rms_q8_8_o (norm1_inv_rms),
        .fsm_state_o    (norm1_fsm)
    );
    // -------------------------------------------------------------------------
    // 5. Sub-Modules M1 + M2 + M3 + M7 + M4:
    //    Hardwired Via-Mask ROM, 3b/6b CSD MAC / HC2 MXFP4, LoRA & Dequantizer
    // -------------------------------------------------------------------------
    logic         rom_cs_en;
    logic [1:0]   rom_bank_sel;
    logic [5:0]   rom_row_addr;
    logic [511:0] rom_rdata;
    logic [191:0] rom_w3b;
    logic [47:0]  rom_out_idx, rom_out_val6b;
    logic [15:0]  rom_grp_scale;
    logic [7:0]   rom_grp_zp;
    logic         rom_rvalid;
    logic [9:0]   rom_active_vias;
    logic [3:0]   rom_bank_active;
    logic         rom_bl_prech;

    assign rom_cs_en    = (state_q == TILE_QKV_PROJ) || (state_q == TILE_O_PROJ_RES1) ||
                          (state_q == TILE_SWIGLU_FFN);
    assign rom_bank_sel = (state_q == TILE_QKV_PROJ) ? 2'd0 :
                          (state_q == TILE_O_PROJ_RES1) ? 2'd1 : 2'd2;
    assign rom_row_addr = {2'b00, step_cnt_q};

    taalas_via_mask_rom_macro #(
        .NUM_BANKS     (4),
        .ROWS          (64),
        .COLS          (512),
        .COLS_3B       (64),
        .OUTLIER_SLOTS (8),
        .MASK_SEED     (32'h5441_414C + TILE_ID)
    ) u_via_mask_rom (
        .clk                (clk),
        .rst_n              (rst_n),
        .sleep_n            (!rom_sleep_en_i && !tile_cg_en_i),
        .sleep_i            (rom_sleep_en_i || tile_cg_en_i),
        .iso_en_i           (rom_sleep_en_i || tile_cg_en_i),
        .cs_en              (rom_cs_en),
        .precharge_en       (rom_cs_en),
        .sa_en              (rom_cs_en),
        .bank_sel_i         (rom_bank_sel),
        .addr_i             (rom_row_addr),
        .prog_en_i          (1'b0),
        .prog_bank_i        ('0),
        .prog_row_i         ('0),
        .prog_wdata_i       ('0),
        .bist_start_i       (1'b0),
        .bist_busy_o        (),
        .bist_done_o        (),
        .bist_crc16_o       (),
        .bist_pass_o        (),
        .rdata_o            (rom_rdata),
        .weights_3b_o       (rom_w3b),
        .outlier_idx_o      (rom_out_idx),
        .outlier_val6b_o    (rom_out_val6b),
        .group_scale_fp16_o (rom_grp_scale),
        .group_zp_int8_o    (rom_grp_zp),
        .rvalid_o           (rom_rvalid),
        .active_vias_o      (rom_active_vias),
        .bank_active_o      (rom_bank_active),
        .bl_precharged_o    (rom_bl_prech),
        .bl_contention_prevented_o ()
    );

    // Pack 16-element Q8.8 activation vector into 16 x INT8 (128 bits) for MAC
    logic [255:0] vmm_src_vec;
    logic [127:0] vmm_act_int8;
    logic         vmm_in_valid;

    assign vmm_src_vec = (state_q == TILE_QKV_PROJ)    ? norm1_vec_q :
                         (state_q == TILE_O_PROJ_RES1) ? attn_vec_q  : norm2_vec_q;
    assign vmm_in_valid = rom_rvalid && (step_cnt_q == 4'd1);

    always_comb begin
        for (int i = 0; i < 16; i++) begin
            vmm_act_int8[i*8 +: 8] = vmm_src_vec[i*16 + 4 +: 8];
        end
    end

    // M2: Multiplierless 3b/6b CSD Wired MAC Array (16-elem x 16-ch)
    logic               csd_mac_valid;
    logic [16*24-1:0]   csd_acc_out;
    logic signed [15:0] csd_act_sum;
    logic [15:0]        csd_zero_saved;

    taalas_3b6b_wired_mac_array #(
        .VEC_LEN      (16),
        .OUT_CHANNELS (16),
        .NUM_OUTLIERS (4)
    ) u_wired_mac (
        .clk              (clk),
        .rst_n            (rst_n),
        .valid_i          (vmm_in_valid),
        .act_vec_i        (vmm_act_int8),
        .w_base_3b_i      ({4{rom_w3b}}),
        .w_out_val_6b_i   ({8{rom_out_val6b}}),
        .w_out_idx_6b_i   ({8{rom_out_idx}}),
        .zero_skip_en_i   (zero_skip_en_i),
        .valid_o          (csd_mac_valid),
        .acc_out_o        (csd_acc_out),
        .act_sum_o        (csd_act_sum),
        .zero_ops_saved_o (csd_zero_saved)
    );
    // M3: HC2 OCP MXFP4 MAC Lane (16-elem x 16-lane)
    logic             mxfp4_valid;
    logic [16*16-1:0] mxfp4_dot_int16;
    logic [16*10-1:0] mxfp4_exp_comb;
    logic [16*32-1:0] mxfp4_fp32_out;
    logic [15:0]      mxfp4_nan_flag;

    taalas_mxfp4_hc2_mac_lane #(
        .BLOCK_SIZE (16),
        .NUM_LANES  (16)
    ) u_mxfp4_mac (
        .clk         (clk),
        .rst_n       (rst_n),
        .valid_i     (vmm_in_valid),
        .act_mxfp4_i (vmm_act_int8[63:0]),
        .act_e8m0_i  (8'd127),
        .w_mxfp4_i   ({2{rom_rdata}}),
        .w_e8m0_i    ({16{8'd127}}),
        .valid_o     (mxfp4_valid),
        .dot_int16_o (mxfp4_dot_int16),
        .exp_comb_o  (mxfp4_exp_comb),
        .fp32_out_o  (mxfp4_fp32_out),
        .nan_flag_o  (mxfp4_nan_flag)
    );

    // M7: Zero-Stall SRAM-Backed LoRA Parallel Overlay Engine
    logic             lora_valid;
    logic [8*24-1:0]  lora_latent_h;
    logic [16*16-1:0] lora_delta_out;
    logic [15:0]      lora_stall_cyc;

    taalas_lora_sram_overlay_engine #(
        .IN_DIM       (16),
        .OUT_CHANNELS (16),
        .MAX_RANK     (8),
        .MAX_SKEW     (8)
    ) u_lora_overlay (
        .clk                 (clk),
        .rst_n               (rst_n),
        .valid_i             (vmm_in_valid),
        .lora_en_i           (lora_en_i),
        .active_rank_i       (lora_rank_i),
        .alpha_over_r_q8_8_i (lora_alpha_q8_8_i),
        .skew_delay_i        (3'd1),
        .act_vec_i           (vmm_act_int8),
        .ext_weights_en_i    (1'b0),
        .lora_a_flat_i       ('0),
        .lora_b_flat_i       ('0),
        .sram_we_i           (local_dma_hit),
        .sram_sel_b_i        (dma_sram_row_i[4]),
        .sram_row_addr_i     (dma_sram_row_i[5:0]),
        .sram_wdata_i        ({2{dma_sram_wdata_i}}),
        .valid_o             (lora_valid),
        .latent_h_o          (lora_latent_h),
        .lora_delta_o        (lora_delta_out),
        .stall_cycles_o      (lora_stall_cyc)
    );

    // M4: Per-Group Zero-Point & Scale Dequantizer + LoRA Fusion
    logic [16*24-1:0] deq_raw_acc_in;
    logic             deq_in_valid, deq_out_valid, deq_sat_flag;
    logic [255:0]     deq_out_vec;
    logic [16*32-1:0] deq_fp32_out;

    always_comb begin
        deq_raw_acc_in = '0;
        for (int ch = 0; ch < 16; ch++) begin
            logic signed [15:0] mx_dot;
            mx_dot = mxfp4_nan_flag[ch] ? 16'sd0 : $signed(mxfp4_dot_int16[ch*16 +: 16]);
            if (eff_hc2_mode) begin
                deq_raw_acc_in[ch*24 +: 24] = {{8{mx_dot[15]}}, mx_dot};
            end else begin
                deq_raw_acc_in[ch*24 +: 24] = csd_acc_out[ch*24 +: 24];
            end
        end
    end
    assign deq_in_valid = eff_hc2_mode ? mxfp4_valid : csd_mac_valid;

    taalas_group_dequant_scale_unit #(
        .OUT_CHANNELS (16),
        .ACC_WIDTH    (24),
        .SCALE_WIDTH  (16),
        .OUT_WIDTH    (16)
    ) u_group_dequant (
        .clk           (clk),
        .rst_n         (rst_n),
        .valid_i       (deq_in_valid),
        .first_group_i (1'b1),
        .last_group_i  (1'b1),
        .raw_acc_i     (deq_raw_acc_in),
        .act_sum_i     (csd_act_sum),
        .w_scale_i     ({16{16'h0100}}),
        .act_scale_i   (16'sd256),
        .w_zp_i        ('0),
        .lora_delta_i  (lora_delta_out),
        .lora_en_i     (lora_en_i),
        .valid_o       (deq_out_valid),
        .dequant_out_o (deq_out_vec),
        .acc_fp32_o    (deq_fp32_out),
        .sat_flag_o    (deq_sat_flag)
    );
    // -------------------------------------------------------------------------
    // 6. Sub-Modules M8 + M5 + M6 + M9:
    //    RoPE Complex Rotation, 16-Bank SECDED 6T SRAM, KV-Cache & Flash-Decode
    // -------------------------------------------------------------------------
    logic         rope_in_valid, rope_out_valid;
    logic [255:0] rope_out_vec;

    assign rope_in_valid = (state_q == TILE_ROPE_KV_APPEND) && (step_cnt_q == 4'd0);

    taalas_rope_cordic_unit #(
        .HEAD_DIM        (16),
        .PAIR_LANES      (8),
        .DATA_W          (16),
        .TRIG_W          (16),
        .THETA_BASE      (500000),
        .SCALE_FACTOR_X8 (8)
    ) u_rope_cordic (
        .clk                 (clk),
        .rst_n               (rst_n),
        .valid_i             (rope_in_valid),
        .is_key_i            (1'b0),
        .head_id_i           (6'd0),
        .pair_chunk_idx_i    (3'd0),
        .token_pos_i         ({5'd0, token_pos_i}),
        .ntk_scale_en_i      (ntk_rope_en_i),
        .bypass_en_i         (1'b0),
        .llama31_scale_mode_i(2'b00),
        .vec_in_i            (qkv_vec_q),
        .valid_o             (rope_out_valid),
        .is_key_o            (),
        .head_id_o           (),
        .pair_chunk_idx_o    (),
        .vec_out_o           (rope_out_vec),
        .cos_monitor_o       (),
        .sin_monitor_o       (),
        .zero_pos_identity_o (),
        .sat_count_o         ()
    );

    // Append the rotated key and value, then feed Flash with ECC-checked
    // SRAM rows. LoRA DMA writes only its separate overlay store.
    localparam int KV_ROWS = MAX_USERS * KV_CONTEXT_DEPTH;
    localparam int KV_ROW_W = (KV_ROWS > 1) ? $clog2(KV_ROWS) : 1;
    logic kv_append_en;
    logic sram_req_valid, sram_req_we, sram_req_bank;
    logic [KV_ROW_W-1:0] sram_req_row;
    logic [63:0] sram_req_wdata, sram_resp_k, sram_resp_v;
    logic sram_resp_valid, sram_sec_err, sram_ded_err;
    logic [127:0] kv_k_deq, kv_v_deq;
    logic [127:0] flash_k_deq, flash_v_deq;

    assign kv_append_en = (state_q == TILE_ROPE_KV_APPEND) && rope_out_valid;

    taalas_hc1_kv_ring #(
        .MAX_USERS          (MAX_USERS),
        .CONTEXT_DEPTH      (KV_CONTEXT_DEPTH)
    ) u_kv_cache_mgr (
        .clk                (clk),
        .rst_n              (rst_n),
        .slot_id_i          (slot_id_i),
        .append_i           (kv_append_en),
        .clear_i            (kv_clear_slot_i),
        .key_i              (rope_out_vec[63:0]),
        .value_i            (qkv_vec_q[127:64]),
        .req_valid_o        (sram_req_valid),
        .req_we_o           (sram_req_we),
        .req_bank_o         (sram_req_bank),
        .req_row_o          (sram_req_row),
        .req_wdata_o        (sram_req_wdata),
        .resp_valid_i       (sram_resp_valid),
        .resp_k_i           (sram_resp_k),
        .resp_v_i           (sram_resp_v),
        .kv_valid_o         (kv_raw_valid),
        .kv_last_o          (kv_raw_last),
        .k_dequant_o        (kv_k_deq),
        .v_dequant_o        (kv_v_deq)
    );

    taalas_kv_pair_sram #(
        .ROWS               (KV_ROWS)
    ) u_sram_macro (
        .clk                (clk),
        .rst_n              (rst_n),
        .req_valid_i        (sram_req_valid),
        .req_we_i           (sram_req_we),
        .req_bank_i         (sram_req_bank),
        .req_row_i          (sram_req_row),
        .req_wdata_i        (sram_req_wdata),
        .resp_valid_o       (sram_resp_valid),
        .resp_k_o           (sram_resp_k),
        .resp_v_o           (sram_resp_v),
        .sec_err_o          (sram_sec_err),
        .ded_err_o          (sram_ded_err)
    );
    // M9: Streaming Single-Pass Online Softmax Flash-Decode Engine
    logic          flash_step_valid, flash_out_valid;
    logic [1023:0] flash_attn_out;
    logic [255:0]  k_shared_q88, v_shared_q88;

    if (KV_ECC_PIPELINE) begin : gen_kv_boundary
        hc1_kv_ecc_boundary u_boundary (
            .clk(clk), .rst_n(rst_n), .valid_i(kv_raw_valid), .last_i(kv_raw_last),
            .k_i(kv_k_deq), .v_i(kv_v_deq), .valid_o(kv_valid), .last_o(kv_last),
            .k_o(flash_k_deq), .v_o(flash_v_deq)
        );
    end else begin : gen_kv_direct
        assign kv_valid = kv_raw_valid;
        assign kv_last = kv_raw_last;
        assign flash_k_deq = kv_k_deq;
        assign flash_v_deq = kv_v_deq;
    end

    always_comb begin
        for (int i = 0; i < 16; i++) begin
            k_shared_q88[i*16 +: 16] = {{4{flash_k_deq[i*8 + 7]}}, flash_k_deq[i*8 +: 8], 4'b0000};
            v_shared_q88[i*16 +: 16] = {{4{flash_v_deq[i*8 + 7]}}, flash_v_deq[i*8 +: 8], 4'b0000};
        end
    end

    taalas_flash_decode_attention #(
        .HEAD_DIM  (16),
        .GQA_RATIO (4),
        .DATA_W    (16),
        .ISOLATE_SCORE_INPUTS (!KV_ECC_PIPELINE),
        .PIPELINE_SCORE      (KV_ECC_PIPELINE)
    ) u_flash_attn (
        .clk               (clk),
        .rst_n             (rst_n),
        .start_seq_i       (kv_append_en),
        .kv_valid_i        (kv_valid),
        .kv_last_i         (kv_last),
        .q_heads_i         ({4{rope_vec_q}}),
        .k_shared_i        (k_shared_q88),
        .v_shared_i        (v_shared_q88),
        .scale_log2e_q8_8_i(16'd92),
        .log2e_scale_en_i  (1'b0),
        .step_valid_o      (flash_step_valid),
        .out_valid_o       (flash_out_valid),
        .attn_out_o        (flash_attn_out),
        .max_score_o       (),
        .denom_sum_o       ()
    );

    // -------------------------------------------------------------------------
    // 7. Sub-Modules M10 (2) + M11:
    //    Post-Attention RMSNorm & Fused SwiGLU FFN Pipe (Gate/Up/SiLU/Down)
    // -------------------------------------------------------------------------
    logic         norm2_start, norm2_busy, norm2_out_valid, norm2_out_last, norm2_done;
    logic [255:0] norm2_y_vec;

    assign norm2_start = (state_q == TILE_PRE_FFN_NORM) && (step_cnt_q == 4'd0);

    taalas_rmsnorm_engine #(
        .HIDDEN_DIM  (32),
        .VEC_W       (16),
        .DATA_W      (16),
        .EPS_DEFAULT (4)
    ) u_post_attn_norm (
        .clk            (clk),
        .rst_n          (rst_n),
        .start_i        (norm2_start),
        .in_valid_i     (1'b1),
        .x_vec_i        (res2_buf_q),
        .eps_q16_i      (16'd4),
        .ext_gamma_en_i (1'b0),
        .gamma_vec_i    ('0),
        .busy_o         (norm2_busy),
        .out_valid_o    (norm2_out_valid),
        .out_last_o     (norm2_out_last),
        .done_o         (norm2_done),
        .y_vec_o        (norm2_y_vec),
        .var_eps_o      (),
        .inv_rms_q8_8_o (),
        .fsm_state_o    ()
    );

    logic          swiglu_in_valid, swiglu_down_valid, swiglu_down_done;
    logic [255:0]  swiglu_silu_vec, swiglu_had_vec;
    logic [127:0]  swiglu_had_int8;
    logic [16*24-1:0] swiglu_down_acc;

    assign swiglu_in_valid = (state_q == TILE_SWIGLU_FFN) && deq_out_valid;

    taalas_swiglu_ffn_pipe #(
        .CHANNELS    (16),
        .DOWN_OUT_CH (16),
        .DATA_W      (16)
    ) u_swiglu_ffn (
        .clk              (clk),
        .rst_n            (rst_n),
        .valid_i          (swiglu_in_valid),
        .first_ffn_grp_i  (1'b1),
        .last_ffn_grp_i   (1'b1),
        .gate_vec_i       (deq_out_vec),
        .up_vec_i         (norm2_vec_q),
        .w_down_3b_i      ({4{rom_w3b}}),
        .silu_valid_o     (),
        .silu_vec_o       (swiglu_silu_vec),
        .hadamard_valid_o (),
        .hadamard_vec_o   (swiglu_had_vec),
        .hadamard_int8_o  (swiglu_had_int8),
        .down_valid_o     (swiglu_down_valid),
        .down_done_o      (swiglu_down_done),
        .down_acc_o       (swiglu_down_acc)
    );
    // -------------------------------------------------------------------------
    // 8. Saturating Residual Adders (Res1 = x_in + O_proj, Res2 = Res1 + FFN_down)
    // -------------------------------------------------------------------------
    function automatic logic signed [15:0] sat24_to_16(input logic signed [23:0] val24);
        begin
            if (val24 > 24'sd32767)       sat24_to_16 = 16'sd32767;
            else if (val24 < -24'sd32768) sat24_to_16 = -16'sd32768;
            else                          sat24_to_16 = val24[15:0];
        end
    endfunction

    logic [255:0] res1_sum_comb, res2_sum_comb;

    always_comb begin
        logic res1_en, res2_en;
        res1_en = (state_q == TILE_O_PROJ_RES1);
        res2_en = (state_q == TILE_SWIGLU_FFN);
        for (int i = 0; i < 16; i++) begin
            logic signed [16:0] s1, s2;
            logic signed [15:0] x_in_i, o_proj_i, r1_i, ffn_d_i;
            logic signed [23:0] raw_ffn24_i;
            x_in_i   = res1_en ? $signed(res1_buf_q[i*16 +: 16])   : 16'sd0;
            o_proj_i = res1_en ? $signed(deq_out_vec[i*16 +: 16])  : 16'sd0;
            s1       = 17'(x_in_i) + 17'(o_proj_i);
            res1_sum_comb[i*16 +: 16] = (s1 > 17'sd32767) ? 16'sd32767 :
                                        (s1 < -17'sd32768) ? -16'sd32768 : s1[15:0];

            r1_i        = res2_en ? $signed(res2_buf_q[i*16 +: 16])       : 16'sd0;
            raw_ffn24_i = res2_en ? $signed(swiglu_down_acc[i*24 +: 24])  : 24'sd0;
            // [STAGE-10 FIX BUG-HC1-008 + STAGE-12 OPERAND ISOLATION]: Clamp signed 24-bit FFN accumulator
            ffn_d_i     = sat24_to_16(raw_ffn24_i);
            s2          = 17'(r1_i) + 17'(ffn_d_i);
            res2_sum_comb[i*16 +: 16] = (s2 > 17'sd32767) ? 16'sd32767 :
                                        (s2 < -17'sd32768) ? -16'sd32768 : s2[15:0];
        end
    end

    // -------------------------------------------------------------------------
    // 9. Master Layer Tile Sequencer FSM Transitions & Datapath Latching
    // -------------------------------------------------------------------------
    always_comb begin
        state_d = state_q;
        unique case (state_q)
            TILE_IDLE:           if (noc_loc_rx_valid && noc_loc_rx_ready) begin
                if (reject_input) state_d = TILE_NOC_EGRESS;
                else if (preview_hit) state_d = TILE_QKV_PROJ;
                else state_d = TILE_PRE_ATTN_NORM;
            end
            TILE_PRE_ATTN_NORM:  if (norm1_done)                        state_d = TILE_QKV_PROJ;
            TILE_QKV_PROJ:       if (deq_out_valid)                     state_d = TILE_ROPE_KV_APPEND;
            TILE_ROPE_KV_APPEND: if (rope_out_valid)                    state_d = TILE_FLASH_DECODE;
            TILE_FLASH_DECODE:   if (flash_out_valid)
                state_d = token_ded_q ? TILE_NOC_EGRESS : TILE_O_PROJ_RES1;
            TILE_O_PROJ_RES1:    if (deq_out_valid)                     state_d = TILE_PRE_FFN_NORM;
            TILE_PRE_FFN_NORM:   if (norm2_done)                        state_d = TILE_SWIGLU_FFN;
            TILE_SWIGLU_FFN:     if (swiglu_down_done)                  state_d = TILE_NOC_EGRESS;
            TILE_NOC_EGRESS:     if (noc_loc_tx_ready)                  state_d = TILE_IDLE;
            default:             state_d = TILE_IDLE;
        endcase
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q     <= TILE_IDLE;
            step_cnt_q  <= 4'd0;
            rx_hdr_q    <= 32'd0;
            token_ded_q <= 1'b0;
            quarantined_slots_q <= '0;
            res1_buf_q  <= 256'd0;
            norm1_vec_q <= 256'd0;
            qkv_vec_q   <= 256'd0;
            rope_vec_q  <= 256'd0;
            attn_vec_q  <= 256'd0;
            res2_buf_q  <= 256'd0;
            norm2_vec_q <= 256'd0;
            final_vec_q <= 256'd0;
        end else begin
            state_q <= state_d;
            if (state_q != state_d) begin
                step_cnt_q <= 4'd0;
            end else if (step_cnt_q < 4'd15) begin
                step_cnt_q <= step_cnt_q + 4'd1;
            end

            if (noc_loc_rx_valid && noc_loc_rx_ready) begin
                rx_hdr_q   <= noc_loc_rx_flit[FLIT_WIDTH-1 -: 32];
                token_ded_q <= reject_input;
                res1_buf_q <= {{(256 - (FLIT_WIDTH - 32)){1'b0}}, noc_loc_rx_flit[FLIT_WIDTH-33:0]};
            end
            if (kv_clear_slot_i) quarantined_slots_q[slot_id_i] <= 1'b0;
            if (noc_loc_rx_valid && noc_loc_rx_ready && reject_input)
                quarantined_slots_q[slot_id_i] <= 1'b1;
            if (kv_raw_valid && sram_ded_err) begin
                // Let the active Flash sequence drain before reporting DED.
                token_ded_q <= 1'b1;
                quarantined_slots_q[slot_id_i] <= 1'b1;
            end
            if (norm1_out_valid)                         norm1_vec_q <= norm1_y_vec;
            if (state_q == TILE_QKV_PROJ && deq_out_valid) qkv_vec_q <= deq_out_vec;
            if (rope_out_valid)                          rope_vec_q  <= rope_out_vec;
            if (flash_out_valid)                         attn_vec_q  <= flash_attn_out[255:0];
            if (state_q == TILE_O_PROJ_RES1 && deq_out_valid) res2_buf_q <= res1_sum_comb;
            if (norm2_out_valid)                         norm2_vec_q <= norm2_y_vec;
            if (swiglu_down_done)                        final_vec_q <= res2_sum_comb;
        end
    end

    assign tile_busy_o         = (state_q != TILE_IDLE) || (noc_skid_occ != 2'd0) || (noc_fifo_occ != 4'd0);
    assign tile_done_pulse_o   = (state_q == TILE_NOC_EGRESS) && noc_loc_tx_ready;
    assign tile_fsm_state_o    = state_q;
    assign layer_out_vec_o     = token_ded_q ? '0 : final_vec_q;
    assign rom_reads_inc_o     = rom_rvalid ? {6'd0, rom_active_vias} : 16'd0;
    assign sram_conflict_inc_o = 8'd0; // K and V use separate banks.
    assign ecc_sec_pulse_o     = sram_sec_err;
    assign ecc_ded_pulse_o     = sram_ded_err;
    assign zero_skip_inc_o     = csd_mac_valid ? csd_zero_saved : 16'd0;
    assign noc_stall_pulse_o   = (!noc_loc_tx_ready && (state_q == TILE_NOC_EGRESS));

    // Inline SVA Formal Invariant: Master Tile FSM stays within valid states [0..8]
    logic past_valid_q;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) past_valid_q <= 1'b0;
        else        past_valid_q <= 1'b1;
    end

    always_ff @(posedge clk) begin
        if (past_valid_q && rst_n) begin
            assert (state_q <= TILE_NOC_EGRESS);
            // PROP_BUG008_SWIGLU_SAT_BOUND: Signed 24-to-16 saturation never wraps sign on overflow
            if ($signed(swiglu_down_acc[23:0]) > 24'sd32767) begin
                PROP_BUG008_SWIGLU_SAT_POS: assert (sat24_to_16($signed(swiglu_down_acc[23:0])) == 16'sd32767);
            end
            if ($signed(swiglu_down_acc[23:0]) < -24'sd32768) begin
                PROP_BUG008_SWIGLU_SAT_NEG: assert (sat24_to_16($signed(swiglu_down_acc[23:0])) == -16'sd32768);
            end
        end
    end

endmodule

// One elastic entry between managed tiles. Empty links fall through without
// adding a cycle. Capture payload and context together only on backpressure.
// Credit still returns at the consuming router's pop, never at this buffer.
module taalas_context_link #(
    parameter int WIDTH = 140,
    parameter bit BUFFERED = 1'b1
) (
    input logic clk, rst_n,
    input logic in_valid,
    output logic in_ready,
    input logic [WIDTH-1:0] in_data,
    output logic out_valid,
    input logic out_ready,
    output logic [WIDTH-1:0] out_data,
    output logic occupied
);
    if (BUFFERED) begin : elastic
        logic [WIDTH-1:0] data_q;
        assign in_ready = !occupied;
        assign out_valid = occupied || in_valid;
        assign out_data = occupied ? data_q : in_data;
        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n) occupied <= 1'b0;
            else if (occupied) begin
                if (out_ready) occupied <= 1'b0;
            end else if (in_valid && !out_ready) begin
                data_q <= in_data;
                occupied <= 1'b1;
            end
        end
    end else begin : direct
        assign occupied = 1'b0;
        assign in_ready = out_ready;
        assign out_valid = in_valid;
        assign out_data = in_data;
    end
endmodule

// A reset domain spans one four-tile row. The technology mapping step
// fans each reset driver out through bounded buffer trees (reset_tree.py).
// Do not gate the CSR clock or reset the CSR that releases soft reset.
module taalas_reset_domains #(parameter int TILES=4) (
    input logic clk, rst_n, soft_reset,
    output logic core_rst_n,
    output logic [TILES-1:0] tile_rst_n
);
    // Release each row and leaf on clock edges. A retained root
    // request gives even a one-cycle software pulse enough time to reach
    // the leaves before the interface opens for the next reset epoch.
    (* keep = "true" *) logic [2:0] release_q;
    wire request_n = rst_n && !soft_reset;
    always_ff @(posedge clk or negedge request_n) begin
        if (!request_n) release_q <= '0;
        else release_q <= {release_q[1:0],1'b1};
    end
    assign core_rst_n = release_q[2];
    for (genvar row=0; row<(TILES+3)/4; row++) begin : rows
        (* keep = "true" *) logic row_n;
        always_ff @(posedge clk or negedge rst_n)
            if (!rst_n) row_n <= 1'b0;
            else row_n <= release_q[0];
        for (genvar col=0; col<4 && row*4+col<TILES; col++) begin : leaves
            (* keep = "true" *) logic leaf_n;
            always_ff @(posedge clk or negedge rst_n)
                if (!rst_n) leaf_n <= 1'b0;
                else leaf_n <= row_n;
            assign tile_rst_n[row*4+col] = leaf_n;
        end
    end
endmodule


// Serialize slot clears at a pipeline boundary. Requests can arrive while
// tiles are busy, and both host control interfaces can request on one edge.
module taalas_kv_clear_fence #(
    parameter int SLOTS = 8,
    localparam int SLOT_W = $clog2(SLOTS)
) (
    input  logic              clk,
    input  logic              rst_n,
    input  logic              pipeline_idle_i,
    input  logic              csr_clear_i,
    input  logic [SLOT_W-1:0] csr_slot_i,
    input  logic              user_clear_i,
    input  logic [SLOT_W-1:0] user_slot_i,
    output logic              busy_o,
    output logic              clear_o,
    output logic [SLOT_W-1:0] slot_o
);
    logic [SLOTS-1:0] pending_q, requests, selected;
    assign requests = ((csr_clear_i ? SLOTS'(1) : '0) << csr_slot_i) |
                      ((user_clear_i ? SLOTS'(1) : '0) << user_slot_i);
    // Rotate only on an actual grant. A repeated request for the just
    // cleared slot remains pending but cannot starve a different user.
    logic [SLOT_W-1:0] start_q;
    logic [SLOTS-1:0] upper, eligible;
    assign upper = pending_q & ({SLOTS{1'b1}} << start_q);
    assign eligible = (|upper) ? upper : pending_q;
    assign selected = eligible & (~eligible + SLOTS'(1));
    assign busy_o = rst_n && (|pending_q || |requests);
    assign clear_o = rst_n && pipeline_idle_i && |pending_q;

    always_comb begin
        slot_o = '0;
        for (int slot = 0; slot < SLOTS; slot++)
            slot_o |= selected[slot] ? SLOT_W'(slot) : '0;
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            start_q <= '0;
            pending_q <= '0;
        end else begin
            if (clear_o)
                start_q <= slot_o == SLOT_W'(SLOTS-1) ? '0 : slot_o + 1'b1;
            pending_q <= (pending_q & ~(clear_o ? selected : '0)) | requests;
        end
    end
endmodule
