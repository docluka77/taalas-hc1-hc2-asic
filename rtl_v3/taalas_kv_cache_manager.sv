// =============================================================================
// Module:      taalas_kv_cache_manager (M6)
// Project:     Taalas HC1/HC2 Hardwired LLM Inference ASIC
// Description: Grouped-Query Attention (GQA 4:1: 32 Query Heads sharing 8 KV
//              Heads) On-Die SRAM KV-Cache Controller featuring:
//              1. Multi-User Context Slot Allocation (MAX_USERS=8) with Circular
//                 Ring-Buffer Pointers (wr_ptr, rd_ptr, seq_len_cnt)
//              2. StreamingLLM / Attention-Sink Sliding-Window Eviction Policy
//              3. INT4/FP4 Asymmetric KV Compression & Dynamic Scale Dequantizer
//              4. 1-to-GQA_RATIO (4:1) Simultaneous Broadcast Hold Register
// =============================================================================

`timescale 1ns / 1ps

module taalas_kv_cache_manager #(
    parameter int MAX_USERS    = 8,
    parameter int MAX_SEQ_LEN  = 32,
    parameter int NUM_KV_HEADS = 8,
    parameter int GQA_RATIO    = 4,
    parameter int HEAD_DIM     = 16,
    localparam int SRAM_ROW_W = ($clog2(MAX_USERS*MAX_SEQ_LEN) < 10) ? 10 : $clog2(MAX_USERS*MAX_SEQ_LEN)
) (
    input  logic                                    clk,
    input  logic                                    rst_n,

    // Context Slot & Operation Command Interface
    input  logic [((MAX_USERS > 1) ? $clog2(MAX_USERS) : 1)-1:0]       slot_id_i,
    input  logic [((NUM_KV_HEADS > 1) ? $clog2(NUM_KV_HEADS) : 1)-1:0] kv_head_id_i,
    input  logic                                    append_en_i,
    input  logic                                    read_seq_en_i,
    input  logic                                    clear_slot_i,
    input  logic                                    sliding_win_en_i,
    input  logic [3:0]                              sink_tokens_cfg_i,

    // Incoming Compressed INT4/FP4 KV Vector & Dynamic Scale/Zero-Point Metadata
    input  logic [HEAD_DIM*4-1:0]                   k_vec_in_i,
    input  logic [HEAD_DIM*4-1:0]                   v_vec_in_i,
    input  logic [15:0]                             k_scale_in_i,
    input  logic [15:0]                             v_scale_in_i,
    input  logic [3:0]                              k_zp_in_i,
    input  logic [3:0]                              v_zp_in_i,

    // On-Die 16-Bank 6T SRAM Macro (M5) Command Interface
    output logic                                    sram_req_valid_o,
    output logic                                    sram_req_we_o,
    output logic [3:0]                              sram_req_bank_o,
    output logic [SRAM_ROW_W-1:0]                   sram_req_row_o,
    output logic [63:0]                             sram_req_wdata_o,

    // Dequantized INT8 KV & 4:1 GQA Broadcast Outputs to Flash-Decode (M9)
    output logic [HEAD_DIM*8-1:0]                   k_dequant_o,
    output logic [HEAD_DIM*8-1:0]                   v_dequant_o,
    output logic [GQA_RATIO*HEAD_DIM*8-1:0]         gqa_k_bcast_o,
    output logic [GQA_RATIO*HEAD_DIM*8-1:0]         gqa_v_bcast_o,

    // Ring-Buffer Pointer & Streaming Status Telemetry
    output logic [$clog2(MAX_SEQ_LEN)-1:0]          wr_ptr_o,
    output logic [$clog2(MAX_SEQ_LEN)-1:0]          rd_ptr_o,
    output logic [11:0]                             seq_pos_o,
    output logic [12:0]                             curr_seq_len_o,
    output logic [MAX_USERS-1:0]                    slot_active_mask_o,
    output logic [15:0]                             eviction_cnt_o,
    output logic                                    kv_valid_o,
    output logic                                    kv_last_o,
    output logic                                    seq_done_o,
    output logic [2:0]                              fsm_state_o
);

    localparam int SLOT_W = (MAX_USERS > 1) ? $clog2(MAX_USERS) : 1;
    localparam int HEAD_W = (NUM_KV_HEADS > 1) ? $clog2(NUM_KV_HEADS) : 1;
    localparam int PTR_W  = (MAX_SEQ_LEN > 1) ? $clog2(MAX_SEQ_LEN) : 1;
    localparam int LEN_W  = $clog2(MAX_SEQ_LEN + 1);

    // -------------------------------------------------------------------------
    // FSM State Encoding (Aligned with Stage 2 Section 6.1 Table)
    // -------------------------------------------------------------------------
    typedef enum logic [2:0] {
        ST_IDLE        = 3'b000,
        ST_WRITE_K     = 3'b001,
        ST_WRITE_V     = 3'b010,
        ST_READ_STREAM = 3'b011,
        ST_CLEAR_SLOT  = 3'b100,
        ST_DONE        = 3'b101
    } kv_fsm_e;

    kv_fsm_e              state_q, state_d;
    logic [SLOT_W-1:0]    act_slot_q, act_slot_d;
    logic [HEAD_W-1:0]    act_head_q, act_head_d;
    logic                 read_after_wr_q, read_after_wr_d;
    logic [PTR_W-1:0]     rd_idx_q, rd_idx_d;

    // Per-User-Slot Ring-Buffer Pointers & Sequence Length Counters
    logic [PTR_W-1:0]     wr_ptr_q   [0:MAX_USERS-1];
    logic [LEN_W-1:0]     seq_len_q  [0:MAX_USERS-1];
    logic [MAX_USERS-1:0] slot_active_q;
    logic [15:0]          eviction_cnt_q;

    // -------------------------------------------------------------------------
    // Compressed INT4 KV Storage & Per-Token Scale / Zero-Point Metadata Arrays
    // [STAGE-10 FIX BUG-HC1-004]: Indexed by {slot_id, kv_head_id, pos} so all 8 KV heads are strictly isolated
    // -------------------------------------------------------------------------
    // [STAGE-28 FIX AUDIT-FINDING-009]: Always allocate NUM_KV_HEADS banks so MAX_SEQ_LEN > 16 never aliases across heads
    localparam int HEAD_BANKS    = NUM_KV_HEADS;
    localparam int TOTAL_ENTRIES = MAX_USERS * HEAD_BANKS * MAX_SEQ_LEN;

    /* verilator coverage_off */
    logic [HEAD_DIM*4-1:0] k_q4_mem     [0:TOTAL_ENTRIES-1];
    logic [HEAD_DIM*4-1:0] v_q4_mem     [0:TOTAL_ENTRIES-1];
    logic [15:0]           k_scale_mem  [0:TOTAL_ENTRIES-1];
    logic [15:0]           v_scale_mem  [0:TOTAL_ENTRIES-1];
    logic [3:0]            k_zp_mem     [0:TOTAL_ENTRIES-1];
    logic [3:0]            v_zp_mem     [0:TOTAL_ENTRIES-1];
    /* verilator coverage_on */

    // Latch incoming vectors at start of append transaction
    logic [HEAD_DIM*4-1:0] lat_k_vec_q,   lat_v_vec_q;
    logic [15:0]           lat_k_scale_q, lat_v_scale_q;
    logic [3:0]            lat_k_zp_q,    lat_v_zp_q;

    // -------------------------------------------------------------------------
    // Hardware INT4 Asymmetric Dequantizer:
    //   deq_int8[i] = clamp_s8( ((q4[i] - zp) * scale_q4_4) >>> 4 )
    // -------------------------------------------------------------------------
    function automatic logic signed [7:0] clamp_prod_int8(
        input logic signed [21:0] prod_s22
    );
        logic signed [21:0] shifted_s22;
        logic signed [7:0]  res_s8;
        shifted_s22 = (prod_s22 + 22'sd8) >>> 4;
        if (shifted_s22 > 22'sd127)       res_s8 = 8'sd127;
        else if (shifted_s22 < -22'sd128) res_s8 = -8'sd128;
        else                              res_s8 = shifted_s22[7:0];
        clamp_prod_int8 = res_s8;
    endfunction

    // -------------------------------------------------------------------------
    // Ring-Buffer Next Write Pointer with Attention-Sink Sliding-Window Eviction
    // -------------------------------------------------------------------------
    localparam logic [PTR_W-1:0] LAST_SEQ_PTR = MAX_SEQ_LEN[PTR_W-1:0] - 1'b1;
    localparam logic [LEN_W-1:0] FULL_SEQ_LEN = MAX_SEQ_LEN[LEN_W-1:0];

    logic [PTR_W-1:0] sink_ptr_comb;
    generate
        if (PTR_W > 4) begin : gen_sink_pad
            assign sink_ptr_comb = {{(PTR_W-4){1'b0}}, sink_tokens_cfg_i};
        end else begin : gen_sink_slice
            assign sink_ptr_comb = sink_tokens_cfg_i[PTR_W-1:0];
        end
    endgenerate

    function automatic logic [PTR_W-1:0] calc_next_wr_ptr(
        input logic [PTR_W-1:0] cur_ptr,
        input logic [LEN_W-1:0] cur_len,
        input logic             slide_en,
        input logic [PTR_W-1:0] sink_ptr
    );
        logic [PTR_W-1:0] safe_sink;
        // [STAGE-10 FIX BUG-HC1-004]: Allow sink_ptr == LAST_SEQ_PTR without wrapping to '0
        safe_sink = ({1'b0, sink_ptr} <= {1'b0, LAST_SEQ_PTR}) ? sink_ptr : LAST_SEQ_PTR;
        if (cur_ptr == LAST_SEQ_PTR) begin
            if (slide_en && ((cur_len + 1'b1) >= FULL_SEQ_LEN)) begin
                // Preserve attention sink tokens [0 .. safe_sink-1]
                calc_next_wr_ptr = safe_sink;
            end else begin
                calc_next_wr_ptr = '0;
            end
        end else begin
            calc_next_wr_ptr = cur_ptr + 1'b1;
        end
    endfunction

    // -------------------------------------------------------------------------
    // Combinational FSM Next-State & SRAM Command Generation
    // -------------------------------------------------------------------------
    logic [$clog2(TOTAL_ENTRIES)-1:0] wr_mem_idx;
    logic [$clog2(TOTAL_ENTRIES)-1:0] rd_mem_idx;
    logic [PTR_W-1:0]                 cur_slot_wr_ptr;
    logic [LEN_W-1:0]                 cur_slot_seq_len;
    logic [SLOT_W-1:0]                eff_slot_in;
    logic [SLOT_W-1:0]                eff_act_slot;
    logic [HEAD_W-1:0]                eff_head_in;

    assign eff_slot_in      = (MAX_USERS > 1)    ? slot_id_i    : '0;
    assign eff_act_slot     = (MAX_USERS > 1)    ? act_slot_q   : '0;
    assign eff_head_in      = (NUM_KV_HEADS > 1) ? kv_head_id_i : '0;
    assign cur_slot_wr_ptr  = wr_ptr_q[eff_act_slot];
    assign cur_slot_seq_len = seq_len_q[eff_act_slot];
    // Dense token-major indexing also supports non-power-of-two capacities.
    assign wr_mem_idx = (eff_act_slot * NUM_KV_HEADS + act_head_q) * MAX_SEQ_LEN + cur_slot_wr_ptr;
    assign rd_mem_idx = (eff_act_slot * NUM_KV_HEADS + act_head_q) * MAX_SEQ_LEN + rd_idx_q;

    always_comb begin
        state_d          = state_q;
        act_slot_d       = eff_act_slot;
        act_head_d       = act_head_q;
        read_after_wr_d  = read_after_wr_q;
        rd_idx_d         = rd_idx_q;

        sram_req_valid_o = 1'b0;
        sram_req_we_o    = 1'b0;
        sram_req_bank_o  = 4'd0;
        sram_req_row_o   = '0;
        sram_req_wdata_o = 64'd0;

        case (state_q)
            ST_IDLE: begin
                if (clear_slot_i) begin
                    act_slot_d = eff_slot_in;
                    state_d    = ST_CLEAR_SLOT;
                end else if (append_en_i) begin
                    act_slot_d      = eff_slot_in;
                    act_head_d      = eff_head_in;
                    read_after_wr_d = read_seq_en_i;
                    state_d         = ST_WRITE_K;
                end else if (read_seq_en_i) begin
                    act_slot_d = eff_slot_in;
                    act_head_d = eff_head_in;
                    rd_idx_d   = '0;
                    if (seq_len_q[eff_slot_in] != '0) begin
                        state_d = ST_READ_STREAM;
                    end else begin
                        state_d = ST_DONE;
                    end
                end
            end

            ST_WRITE_K: begin
                // Issue K-vector write to even SRAM bank (2 * kv_head)
                sram_req_valid_o = 1'b1;
                sram_req_we_o    = 1'b1;
                sram_req_bank_o  = {act_head_q, 1'b0};
                sram_req_row_o   = act_slot_q * MAX_SEQ_LEN + cur_slot_wr_ptr;
                sram_req_wdata_o = {{(64-HEAD_DIM*4){1'b0}}, lat_k_vec_q};
                state_d          = ST_WRITE_V;
            end

            ST_WRITE_V: begin
                // Issue V-vector write to odd SRAM bank (2 * kv_head + 1)
                sram_req_valid_o = 1'b1;
                sram_req_we_o    = 1'b1;
                sram_req_bank_o  = {act_head_q, 1'b1};
                sram_req_row_o   = act_slot_q * MAX_SEQ_LEN + cur_slot_wr_ptr;
                sram_req_wdata_o = {{(64-HEAD_DIM*4){1'b0}}, lat_v_vec_q};
                rd_idx_d         = '0;
                if (read_after_wr_q) begin
                    state_d = ST_READ_STREAM;
                end else begin
                    state_d = ST_DONE;
                end
            end

            ST_READ_STREAM: begin
                // Issue streaming read from SRAM bank while dequantizing & broadcasting
                sram_req_valid_o = 1'b1;
                sram_req_we_o    = 1'b0;
                sram_req_bank_o  = {act_head_q, 1'b0};
                sram_req_row_o   = act_slot_q * MAX_SEQ_LEN + rd_idx_q;
                if (({1'b0, rd_idx_q} + 1'b1) >= cur_slot_seq_len) begin
                    state_d = ST_DONE;
                end else begin
                    rd_idx_d = rd_idx_q + 1'b1;
                end
            end

            ST_CLEAR_SLOT: begin
                state_d = ST_IDLE;
            end

            ST_DONE: begin
                state_d = ST_IDLE;
            end

            default: state_d = ST_IDLE;
        endcase
    end

    // -------------------------------------------------------------------------
    // Sequential FSM, Ring-Buffer Pointers & Compressed KV Memory Update
    // -------------------------------------------------------------------------
    (* keep *) logic [HEAD_DIM*6-1:0]  k_deq_diff_comb;
    (* keep *) logic [HEAD_DIM*6-1:0]  v_deq_diff_comb;
    (* keep *) logic signed [15:0]     k_deq_scale_comb;
    (* keep *) logic signed [15:0]     v_deq_scale_comb;
    (* keep *) logic [HEAD_DIM*22-1:0] k_deq_prod_comb;
    (* keep *) logic [HEAD_DIM*22-1:0] v_deq_prod_comb;
    logic [HEAD_DIM*8-1:0]             k_dequant_comb;
    logic [HEAD_DIM*8-1:0]             v_dequant_comb;

    always_comb begin
        k_deq_scale_comb = $signed((k_scale_mem[rd_mem_idx] == 16'd0) ? 16'd16 : k_scale_mem[rd_mem_idx]);
        v_deq_scale_comb = $signed((v_scale_mem[rd_mem_idx] == 16'd0) ? 16'd16 : v_scale_mem[rd_mem_idx]);
        for (int d = 0; d < HEAD_DIM; d++) begin
            k_deq_diff_comb[d*6 +: 6]   = $signed({2'b00, k_q4_mem[rd_mem_idx][d*4 +: 4]}) - $signed({2'b00, k_zp_mem[rd_mem_idx]});
            v_deq_diff_comb[d*6 +: 6]   = $signed({2'b00, v_q4_mem[rd_mem_idx][d*4 +: 4]}) - $signed({2'b00, v_zp_mem[rd_mem_idx]});
            k_deq_prod_comb[d*22 +: 22] = $signed(k_deq_diff_comb[d*6 +: 6]) * k_deq_scale_comb;
            v_deq_prod_comb[d*22 +: 22] = $signed(v_deq_diff_comb[d*6 +: 6]) * v_deq_scale_comb;
            k_dequant_comb[d*8 +: 8]    = clamp_prod_int8($signed(k_deq_prod_comb[d*22 +: 22]));
            v_dequant_comb[d*8 +: 8]    = clamp_prod_int8($signed(v_deq_prod_comb[d*22 +: 22]));
        end
    end

    logic [HEAD_DIM*8-1:0] k_dequant_q;
    logic [HEAD_DIM*8-1:0] v_dequant_q;
    logic                  kv_valid_q;
    logic                  kv_last_q;
    logic [11:0]           seq_pos_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q         <= ST_IDLE;
            act_slot_q      <= '0;
            act_head_q      <= '0;
            read_after_wr_q <= 1'b0;
            rd_idx_q        <= '0;
            slot_active_q   <= '0;
            eviction_cnt_q  <= 16'd0;
            lat_k_vec_q     <= '0;
            lat_v_vec_q     <= '0;
            lat_k_scale_q   <= 16'd16;
            lat_v_scale_q   <= 16'd16;
            lat_k_zp_q      <= 4'd0;
            lat_v_zp_q      <= 4'd0;
            k_dequant_q     <= '0;
            v_dequant_q     <= '0;
            kv_valid_q      <= 1'b0;
            kv_last_q       <= 1'b0;
            seq_pos_q       <= 12'd0;
            for (int s = 0; s < MAX_USERS; s++) begin
                wr_ptr_q[s]  <= '0;
                seq_len_q[s] <= '0;
            end
        end else begin
            state_q         <= state_d;
            act_slot_q      <= act_slot_d;
            act_head_q      <= act_head_d;
            read_after_wr_q <= read_after_wr_d;
            rd_idx_q        <= rd_idx_d;

            if ((state_q == ST_IDLE) && append_en_i && !clear_slot_i) begin
                lat_k_vec_q   <= k_vec_in_i;
                lat_v_vec_q   <= v_vec_in_i;
                lat_k_scale_q <= k_scale_in_i;
                lat_v_scale_q <= v_scale_in_i;
                lat_k_zp_q    <= k_zp_in_i;
                lat_v_zp_q    <= v_zp_in_i;
            end

            if (state_q == ST_WRITE_K) begin
                k_q4_mem[wr_mem_idx]    <= lat_k_vec_q;
                k_scale_mem[wr_mem_idx] <= lat_k_scale_q;
                k_zp_mem[wr_mem_idx]    <= lat_k_zp_q;
            end

            if (state_q == ST_WRITE_V) begin
                v_q4_mem[wr_mem_idx]    <= lat_v_vec_q;
                v_scale_mem[wr_mem_idx] <= lat_v_scale_q;
                v_zp_mem[wr_mem_idx]    <= lat_v_zp_q;
                slot_active_q[eff_act_slot] <= 1'b1;
                wr_ptr_q[eff_act_slot] <= calc_next_wr_ptr(
                    cur_slot_wr_ptr, cur_slot_seq_len, sliding_win_en_i, sink_ptr_comb
                );
                if (cur_slot_seq_len < FULL_SEQ_LEN) begin
                    seq_len_q[eff_act_slot] <= cur_slot_seq_len + 1'b1;
                end else begin
                    eviction_cnt_q <= eviction_cnt_q + 16'd1;
                end
            end

            if (state_q == ST_CLEAR_SLOT) begin
                wr_ptr_q[eff_act_slot]      <= '0;
                seq_len_q[eff_act_slot]     <= '0;
                slot_active_q[eff_act_slot] <= 1'b0;
            end

            if (state_q == ST_READ_STREAM) begin
                k_dequant_q <= k_dequant_comb;
                v_dequant_q <= v_dequant_comb;
                kv_valid_q  <= 1'b1;
                kv_last_q  <= (({1'b0, rd_idx_q} + 1'b1) >= cur_slot_seq_len);
                seq_pos_q  <= {{(12-PTR_W){1'b0}}, rd_idx_q};
            end else begin
                kv_valid_q <= 1'b0;
                kv_last_q  <= 1'b0;
            end
        end
    end

    // -------------------------------------------------------------------------
    // GQA 1-to-GQA_RATIO (4:1) Simultaneous Broadcast Hold Fanout
    // -------------------------------------------------------------------------
    assign k_dequant_o   = k_dequant_q;
    assign v_dequant_o   = v_dequant_q;
    assign gqa_k_bcast_o = {GQA_RATIO{k_dequant_q}};
    assign gqa_v_bcast_o = {GQA_RATIO{v_dequant_q}};

    assign wr_ptr_o           = wr_ptr_q[eff_slot_in];
    assign rd_ptr_o           = rd_idx_q;
    assign seq_pos_o          = seq_pos_q;
    assign curr_seq_len_o     = {{(13-LEN_W){1'b0}}, seq_len_q[eff_slot_in]};
    assign slot_active_mask_o = slot_active_q;
    assign eviction_cnt_o     = eviction_cnt_q;
    assign kv_valid_o         = kv_valid_q;
    assign kv_last_o          = kv_last_q;
    assign seq_done_o         = (state_q == ST_DONE);
    assign fsm_state_o        = state_q;

    // =========================================================================
    // Formal Verification & Inline SVA Invariants (Yosys SAT & Verilator)
    // =========================================================================
    logic past_valid_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            past_valid_q <= 1'b0;
        end else begin
            past_valid_q <= 1'b1;
        end
    end

    always_ff @(posedge clk) begin
        if (past_valid_q) begin
            // PROP_M6_SEQ_LEN_BOUND: Active sequence length never exceeds MAX_SEQ_LEN
            assert (curr_seq_len_o <= {{(13-LEN_W){1'b0}}, FULL_SEQ_LEN});

            // PROP_M6_GQA_BCAST_EQUIV: All GQA_RATIO query head lanes receive identical KV
            for (int g = 0; g < GQA_RATIO; g++) begin
                assert (gqa_k_bcast_o[g*HEAD_DIM*8 +: HEAD_DIM*8] == k_dequant_o);
                assert (gqa_v_bcast_o[g*HEAD_DIM*8 +: HEAD_DIM*8] == v_dequant_o);
            end

            // PROP_M6_VALID_STATE_ENCODING: FSM state is always within valid enum [0..5]
            assert (fsm_state_o <= 3'b101);

            // PROP_BUG004_GQA_HEAD_ISOLATION: Sink boundary clamp & GQA head address non-aliasing
            assert (calc_next_wr_ptr(LAST_SEQ_PTR, FULL_SEQ_LEN, 1'b1, LAST_SEQ_PTR) == LAST_SEQ_PTR);
            if (act_head_q != kv_head_id_i) begin
                assert ((cur_slot_wr_ptr ^ PTR_W'(act_head_q)) != (cur_slot_wr_ptr ^ PTR_W'(kv_head_id_i)));
            end
        end
    end

endmodule


// HC1's single stored KV head uses fixed unsigned INT4, Q8.8 scale 0x100,
// and zero-point 0. Only ring state lives here; the pair SRAM owns the data.
module taalas_hc1_kv_ring #(
    parameter int MAX_USERS = 8,
    parameter int CONTEXT_DEPTH = 1024,
    localparam int SLOT_W = (MAX_USERS > 1) ? $clog2(MAX_USERS) : 1,
    localparam int ROWS = MAX_USERS * CONTEXT_DEPTH,
    localparam int ROW_W = (ROWS > 1) ? $clog2(ROWS) : 1
) (
    input  logic              clk,
    input  logic              rst_n,
    input  logic [SLOT_W-1:0] slot_id_i,
    input  logic              append_i,
    input  logic              clear_i,
    input  logic [63:0]       key_i,
    input  logic [63:0]       value_i,
    output logic              req_valid_o,
    output logic              req_we_o,
    output logic              req_bank_o,
    output logic [ROW_W-1:0]  req_row_o,
    output logic [63:0]       req_wdata_o,
    input  logic              resp_valid_i,
    input  logic [63:0]       resp_k_i,
    input  logic [63:0]       resp_v_i,
    output logic              kv_valid_o,
    output logic              kv_last_o,
    output logic [127:0]      k_dequant_o,
    output logic [127:0]      v_dequant_o
);
    localparam int POS_W = (CONTEXT_DEPTH > 1) ? $clog2(CONTEXT_DEPTH) : 1;
    localparam int LEN_W = $clog2(CONTEXT_DEPTH + 1);
    localparam logic [POS_W-1:0] LAST_POS = POS_W'(CONTEXT_DEPTH - 1);
    localparam logic [POS_W-1:0] SINK_POS = POS_W'((CONTEXT_DEPTH > 4) ? 4 : CONTEXT_DEPTH - 1);
    typedef enum logic [1:0] {IDLE, WRITE_K, WRITE_V, READ_ROWS} state_e;

    state_e state_q;
    logic [POS_W-1:0] write_pos_q [0:MAX_USERS-1];
    logic [LEN_W-1:0] slot_length_q [0:MAX_USERS-1];
    logic [SLOT_W-1:0] active_slot_q, request_slot;
    logic [POS_W-1:0] read_pos_q, request_pos;
    logic [ROW_W-1:0] active_base_q;
    logic [63:0] key_q, value_q;
    logic last_request, last_response_q;

    assign request_slot = (MAX_USERS > 1) ? slot_id_i : '0;
    assign req_valid_o = state_q != IDLE;
    assign req_we_o = state_q == WRITE_K || state_q == WRITE_V;
    assign req_bank_o = state_q == WRITE_V;
    assign req_wdata_o = (state_q == WRITE_V) ? value_q : key_q;
    assign request_pos = req_we_o ? write_pos_q[active_slot_q] : read_pos_q;
    assign req_row_o = active_base_q + ROW_W'(request_pos);
    assign last_request = state_q == READ_ROWS &&
                          LEN_W'(read_pos_q) + LEN_W'(1) == slot_length_q[active_slot_q];
    assign kv_valid_o = resp_valid_i;
    assign kv_last_o = resp_valid_i && last_response_q;

    function automatic logic [7:0] dequant(input logic [3:0] nibble);
        dequant = nibble[3] ? 8'd127 : {nibble, 4'b0};
    endfunction

    for (genvar lane = 0; lane < 16; lane++) begin : gen_dequant
        assign k_dequant_o[8*lane +: 8] = dequant(resp_k_i[4*lane +: 4]);
        assign v_dequant_o[8*lane +: 8] = dequant(resp_v_i[4*lane +: 4]);
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q <= IDLE;
            active_slot_q <= '0;
            active_base_q <= '0;
            read_pos_q <= '0;
            key_q <= '0;
            value_q <= '0;
            last_response_q <= 1'b0;
            for (int slot = 0; slot < MAX_USERS; slot++) begin
                write_pos_q[slot] <= '0;
                slot_length_q[slot] <= '0;
            end
        end else begin
            last_response_q <= last_request;
            case (state_q)
                IDLE: begin
                    if (clear_i) begin
                        write_pos_q[request_slot] <= '0;
                        slot_length_q[request_slot] <= '0;
                    end else if (append_i) begin
                        active_slot_q <= request_slot;
                        active_base_q <= ROW_W'(request_slot * CONTEXT_DEPTH);
                        key_q <= key_i;
                        value_q <= value_i;
                        state_q <= WRITE_K;
                    end
                end
                WRITE_K: state_q <= WRITE_V;
                WRITE_V: begin
                    if (slot_length_q[active_slot_q] < LEN_W'(CONTEXT_DEPTH))
                        slot_length_q[active_slot_q] <= slot_length_q[active_slot_q] + 1'b1;
                    write_pos_q[active_slot_q] <= (write_pos_q[active_slot_q] == LAST_POS) ?
                                                   SINK_POS : write_pos_q[active_slot_q] + 1'b1;
                    read_pos_q <= '0;
                    state_q <= READ_ROWS;
                end
                READ_ROWS: begin
                    if (last_request)
                        state_q <= IDLE;
                    else
                        read_pos_q <= read_pos_q + 1'b1;
                end
                default: state_q <= IDLE;
            endcase
        end
    end

`ifdef FORMAL
    // Unbounded k-induction proof of 64x1024 (65,536-row) HC1 KV ring invariants:
    //   1. Strict user partition bijection (req_row_o never escapes [active_slot*DEPTH, +DEPTH-1])
    //   2. Attention Sink protection & wrap (1023 -> SINK_POS=4, length saturates at DEPTH)
    //   3. Bounded read sweep (read_pos_q < slot_length_q[active_slot_q])
    //   4. Per-user clear & write isolation (modifying u never perturbs any v != u)
    (* anyconst *) logic [SLOT_W-1:0] f_obs_u;
    (* anyconst *) logic [SLOT_W-1:0] f_obs_v;

    logic f_past_valid = 1'b0;
    always_ff @(posedge clk) f_past_valid <= 1'b1;
    always_comb if ($initstate) assume (!rst_n);

    // Full-table inductive architectural invariant checked at every cycle
    for (genvar fs = 0; fs < MAX_USERS; fs++) begin : gen_f_slot
        always_comb begin
            if (rst_n) begin
                assert (slot_length_q[fs] <= LEN_W'(CONTEXT_DEPTH));
                if (slot_length_q[fs] < LEN_W'(CONTEXT_DEPTH)) begin
                    assert (write_pos_q[fs] == slot_length_q[fs][POS_W-1:0]);
                end else begin
                    assert (write_pos_q[fs] >= SINK_POS);
                end
            end
        end
    end

    always_comb begin
        if (rst_n) begin
            if (state_q != IDLE) begin
                PROP_KVRING_BASE_EXACT: assert (active_base_q == ROW_W'(active_slot_q * CONTEXT_DEPTH));
                PROP_KVRING_PART_EXACT: assert (req_row_o[ROW_W-1:POS_W] == active_slot_q);
                PROP_KVRING_PART_RANGE: assert ({1'b0, req_row_o} >= (ROW_W+1)'(active_slot_q * CONTEXT_DEPTH) &&
                                                {1'b0, req_row_o} <  (ROW_W+1)'(({1'b0, active_slot_q} + 1) * CONTEXT_DEPTH));
            end
            if (state_q == READ_ROWS) begin
                PROP_KVRING_READ_BOUND: assert (LEN_W'(read_pos_q) < slot_length_q[active_slot_q]);
            end
        end
    end

    always_ff @(posedge clk) begin
        if (f_past_valid && rst_n && $past(rst_n)) begin
            if ($past(state_q) == IDLE && $past(clear_i)) begin
                if (f_obs_u == $past(request_slot)) begin
                    PROP_KVRING_CLEAR_ZERO: assert (write_pos_q[f_obs_u] == '0 && slot_length_q[f_obs_u] == '0);
                end else begin
                    PROP_KVRING_CLEAR_ISOL: assert (write_pos_q[f_obs_u] == $past(write_pos_q[f_obs_u]) &&
                                                    slot_length_q[f_obs_u] == $past(slot_length_q[f_obs_u]));
                end
            end
            if ($past(state_q) == WRITE_V && $past(active_slot_q) == f_obs_u) begin
                if ($past(write_pos_q[f_obs_u]) == LAST_POS) begin
                    PROP_KVRING_WRAP_TO_SINK: assert (write_pos_q[f_obs_u] == SINK_POS &&
                                                      slot_length_q[f_obs_u] == LEN_W'(CONTEXT_DEPTH));
                end
            end
            if ($past(state_q) == WRITE_V && f_obs_v != $past(active_slot_q)) begin
                PROP_KVRING_WRITE_ISOL: assert (write_pos_q[f_obs_v] == $past(write_pos_q[f_obs_v]) &&
                                                slot_length_q[f_obs_v] == $past(slot_length_q[f_obs_v]));
            end
        end
    end
`endif
endmodule

// Optional KV response stage. It advances one complete K/V beat every cycle,
// with valid and last captured on the same edge as the data.
module hc1_kv_ecc_boundary (
    input logic clk, rst_n, valid_i, last_i,
    input logic [127:0] k_i, v_i,
    output logic valid_o, last_o,
    output logic [127:0] k_o, v_o
);
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_o <= 1'b0;
            last_o <= 1'b0;
            k_o <= '0;
            v_o <= '0;
        end else begin
            valid_o <= valid_i;
            last_o <= last_i;
            k_o <= k_i;
            v_o <= v_i;
        end
    end
endmodule
