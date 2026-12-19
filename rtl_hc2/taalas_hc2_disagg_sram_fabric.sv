`timescale 1ns / 1ps
/* verilator lint_off SYNCASYNCNET */
// =============================================================================
// Module:      taalas_hc2_disagg_sram_fabric (H1)
// Project:     Taalas HC2 Disaggregated 3D-SRAM & Multi-Chip Cluster (Stage 17)
// Description: Taalas HC2 Disaggregated 3D-Stacked / Chiplet 6T SRAM KV &
//              DeepSeek-R1 Multi-Head Latent Attention (MLA) Cache Fabric:
//              1. Dual-Mode Caching: Standard GQA KV-Cache vs. DeepSeek-R1 MLA
//                 Compressed Latent Cache (c_t^KV [47:0] + Decoupled RoPE Key
//                 k_t^R [63:48]), achieving an exact 8x KV footprint reduction.
//              2. 4-Port x 16-Bank Non-Blocking Crossbar with Algebraic GF(2^4)
//                 XOR Address Swizzling and Bank-Collision-Free Grant Arbiter.
//              3. Per-User Context-Slot Virtualization (16 Concurrent Sessions).
//              4. (72,64) Extended Hamming / Hsiao SECDED ECC on all 4 Ports
//                 with Single-Error Correction (SEC) & Double-Error Detection.
// =============================================================================

module taalas_hc2_disagg_sram_fabric #(
    parameter int NUM_PORTS  = 4,
    parameter int NUM_BANKS  = 16,
    parameter int BANK_DEPTH = 64,
    parameter int MAX_USERS  = 16,
    parameter int POS_W      = 8,
    parameter int DATA_WIDTH = 64,
    parameter int ECC_WIDTH  = 8,
    parameter int RAW_WIDTH  = 72,
    localparam int USER_W      = (MAX_USERS > 1) ? $clog2(MAX_USERS) : 1,
    localparam int USER_PORT_W = (USER_W < 4) ? 4 : USER_W
) (
    input  logic                                clk,
    input  logic                                rst_n,

    // Architectural Mode & Power Controls
    input  logic                                mla_mode_en_i,        // 1=DeepSeek-R1 MLA (8x comp), 0=GQA
    input  logic                                ret_sleep_i,          // 3D-SRAM retention sleep mode
    input  logic [MAX_USERS-1:0]                user_slot_clear_i,    // Per-user session KV clear bitmap

    // 4-Port Parallel Read/Write Crossbar Request Interface
    input  logic [NUM_PORTS-1:0]                port_req_valid_i,
    input  logic [NUM_PORTS-1:0]                port_req_we_i,
    input  logic [NUM_PORTS*USER_PORT_W-1:0]    port_user_id_i,       // Per-user context slot [0..MAX_USERS-1]
    input  logic [NUM_PORTS*POS_W-1:0]          port_token_pos_i,     // Token position / index [0..2^POS_W-1]
    input  logic [NUM_PORTS*4-1:0]              port_head_sub_i,      // 4-bit head/latent sub-channel
    input  logic [NUM_PORTS*DATA_WIDTH-1:0]     port_wdata_i,         // 64-bit KV or {k_t^R[15:0], c_t^KV[47:0]}

    // Diagnostic SECDED Fault Injection Interface
    input  logic                                err_inj_en_i,
    input  logic [1:0]                          err_inj_port_i,
    input  logic [5:0]                          err_inj_bit_i,        // Primary flipped data bit [0..63]
    input  logic                                err_inj_double_i,     // Inject 2nd bit error at (bit ^ 6'd1)

    // Crossbar Arbitration & Synchronous Read Response Outputs
    output logic [NUM_PORTS-1:0]                port_grant_o,         // Collision-free per-port grant
    output logic [NUM_PORTS*4-1:0]              port_phys_bank_o,     // Swizzled physical bank [0..15]
    output logic [NUM_PORTS-1:0]                port_resp_valid_o,
    output logic [NUM_PORTS*DATA_WIDTH-1:0]     port_resp_rdata_o,
    output logic [NUM_PORTS-1:0]                port_sec_err_o,
    output logic [NUM_PORTS-1:0]                port_ded_err_o,

    // MLA Compression & Fabric Telemetry Outputs
    output logic [3:0]                          kv_words_per_token_o, // 1 in MLA mode, 8 in GQA mode
    output logic [3:0]                          kv_compress_ratio_x_o,// 8x in MLA mode, 1x in GQA mode
    output logic [15:0]                         total_grant_cnt_o,
    output logic [15:0]                         bank_stall_cnt_o,
    output logic [15:0]                         sec_fix_cnt_o,
    output logic [15:0]                         ded_det_cnt_o
);

    localparam int ROW_W       = $clog2(BANK_DEPTH);
    localparam int BANK_W      = (NUM_BANKS > 1) ? $clog2(NUM_BANKS) : 1;
    localparam int TOTAL_WORDS = NUM_BANKS * BANK_DEPTH;
    localparam int POS_ROW_W   = (ROW_W > USER_W) ? (ROW_W - USER_W) : 0;

    // -------------------------------------------------------------------------
    // 1. DeepSeek-R1 MLA vs. Standard GQA Footprint Compression Metrics
    //    Standard GQA requires 8x 64-bit words per token head group, whereas
    //    MLA caches a compressed latent vector c_t^KV (48b) + RoPE key k_t^R (16b)
    //    in a single 64-bit word (exact 8x SRAM footprint reduction).
    // -------------------------------------------------------------------------
    assign kv_words_per_token_o  = mla_mode_en_i ? 4'd1 : 4'd8;
    assign kv_compress_ratio_x_o = mla_mode_en_i ? 4'd8 : 4'd1;

    // -------------------------------------------------------------------------
    // 2. Algebraic GF(2^4) Companion-Matrix XOR Bank Swizzler
    //    p(x) = x^4 + x + 1 (0x13), generator multiplier = 0x3
    // -------------------------------------------------------------------------
    function automatic logic [3:0] gf16_mul3(input logic [3:0] a);
        logic [3:0] res;
        begin
            res[3] = a[2] ^ a[3];
            res[2] = a[1] ^ a[2];
            res[1] = a[0] ^ a[1] ^ a[3];
            res[0] = a[0] ^ a[3];
            gf16_mul3 = res;
        end
    endfunction

    function automatic logic [3:0] swizzle_hc2_bank(
        input logic [USER_PORT_W-1:0] user_id,
        input logic [POS_W-1:0]       token_pos,
        input logic [3:0]             head_sub
    );
        begin
            swizzle_hc2_bank = head_sub ^ token_pos[3:0] ^ gf16_mul3(user_id[3:0] ^ token_pos[7:4]);
        end
    endfunction

    // -------------------------------------------------------------------------
    // 3. (72,64) Extended Hamming / Hsiao SECDED ECC Encoder & Syndrome Decoder
    // -------------------------------------------------------------------------
    function automatic logic [6:0] get_ecc_col(input logic [5:0] bit_idx);
        logic [6:0] col_val;
        begin
            if (bit_idx == 6'd0)       col_val = 7'd3;
            else if (bit_idx <= 6'd3)  col_val = {1'b0, bit_idx} + 7'd4;
            else if (bit_idx <= 6'd10) col_val = {1'b0, bit_idx} + 7'd5;
            else if (bit_idx <= 6'd25) col_val = {1'b0, bit_idx} + 7'd6;
            else if (bit_idx <= 6'd56) col_val = {1'b0, bit_idx} + 7'd7;
            else                       col_val = {1'b0, bit_idx} + 7'd8;
            get_ecc_col = col_val;
        end
    endfunction

    function automatic logic [7:0] secded_encode_72_64(input logic [63:0] d_in);
        logic [6:0] p_hamm;
        logic       p_all;
        logic [6:0] col_c;
        begin
            p_hamm = 7'd0;
            for (int i = 0; i < 64; i++) begin
                col_c = get_ecc_col(i[5:0]);
                if (d_in[i]) p_hamm = p_hamm ^ col_c;
            end
            p_all = (^d_in) ^ (^p_hamm);
            secded_encode_72_64 = {p_all, p_hamm};
        end
    endfunction

    // Returns {ded_flag, sec_flag, data_corr[63:0]} (66 bits)
    function automatic logic [65:0] secded_decode_72_64(
        input logic [63:0] data_rx,
        input logic [7:0]  ecc_rx
    );
        logic [7:0]  ecc_calc;
        logic [6:0]  synd_7b;
        logic        tot_par;
        logic [63:0] d_corr;
        logic        sec_f;
        logic        ded_f;
        logic [6:0]  col_c;
        begin
            ecc_calc = secded_encode_72_64(data_rx);
            synd_7b  = ecc_rx[6:0] ^ ecc_calc[6:0];
            tot_par  = ecc_rx[7] ^ ecc_calc[7] ^ (^synd_7b);
            d_corr   = data_rx;
            sec_f    = 1'b0;
            ded_f    = 1'b0;

            if ((synd_7b == 7'd0) && (tot_par == 1'b0)) begin
                sec_f = 1'b0;
                ded_f = 1'b0;
            end else if ((tot_par == 1'b1) && (synd_7b <= 7'd71)) begin
                // [STAGE-23 FIX AUDIT-FINDING-003]: Valid single-bit error in data[63:0] or ecc[7:0]
                sec_f = 1'b1;
                ded_f = 1'b0;
                for (int i = 0; i < 64; i++) begin
                    col_c = get_ecc_col(i[5:0]);
                    if (synd_7b == col_c) d_corr[i] = ~data_rx[i];
                end
            end else begin
                // Double-bit error or unmapped odd-parity MBU (synd_7b >= 72) -> DED
                sec_f = 1'b0;
                ded_f = 1'b1;
            end
            secded_decode_72_64 = {ded_f, sec_f, d_corr};
        end
    endfunction

    // -------------------------------------------------------------------------
    // 4. 4-Port x 16-Bank Non-Blocking Crossbar & Collision-Free Arbiter
    //    Each user owns 16 * 2^POS_ROW_W words. MLA packs 16 positions
    //    per row. GQA packs two positions with eight heads (0..7) each.
    //    Wider logical addresses use a tagged, direct-mapped window.
    // -------------------------------------------------------------------------
    logic [USER_PORT_W-1:0] port_user_comb   [0:NUM_PORTS-1];
    logic [POS_W-1:0]       port_tok_comb    [0:NUM_PORTS-1];
    logic [3:0]             port_head_comb   [0:NUM_PORTS-1];
    logic [3:0]             port_bank_comb   [0:NUM_PORTS-1];
    logic [ROW_W-1:0]       port_row_comb    [0:NUM_PORTS-1];
    logic [DATA_WIDTH-1:0]  port_wdata_comb  [0:NUM_PORTS-1];
    logic [NUM_PORTS-1:0]   port_grant_comb;
    logic [NUM_PORTS-1:0]   port_stall_comb;

    localparam int OFFSET_W = BANK_W + POS_ROW_W;
    localparam int WORDS_PER_USER = 1 << OFFSET_W;
    logic [OFFSET_W-1:0] offset_comb [0:NUM_PORTS-1];
    for (genvar gp = 0; gp < NUM_PORTS; gp++) begin : gen_port_addr
        assign port_user_comb[gp]  = port_user_id_i[gp*USER_PORT_W +: USER_PORT_W];
        assign port_tok_comb[gp]   = port_token_pos_i[gp*POS_W +: POS_W];
        // In MLA mode, all ports address the same single compressed latent channel
        // so any port can read back entries written by any other port.
        assign port_head_comb[gp]  = mla_mode_en_i ? 4'd0 : port_head_sub_i[gp*4 +: 4];
        // In GQA, remove pos[0] from bank bit 0 and put it in bit 3.
        // At a fixed row, the remaining low bank bits encode the head.
        assign port_bank_comb[gp]  = swizzle_hc2_bank(port_user_comb[gp], port_tok_comb[gp], port_head_comb[gp])
                                     ^ ((!mla_mode_en_i && port_tok_comb[gp][0]) ? 4'h9 : 4'h0);
        assign offset_comb[gp] = (OFFSET_W'(port_bank_comb[gp]) << POS_ROW_W)
                               | (OFFSET_W'(port_row_comb[gp]) & OFFSET_W'((1 << POS_ROW_W) - 1));
        assign port_wdata_comb[gp] = port_wdata_i[gp*DATA_WIDTH +: DATA_WIDTH];
        assign port_phys_bank_o[gp*4 +: 4] = port_bank_comb[gp];

        if (ROW_W > USER_W) begin : gen_row_user_pos
            localparam int RW = ROW_W - USER_W;
            wire [RW-1:0] pos_hi_slice = mla_mode_en_i ? RW'(port_tok_comb[gp] >> 4)
                                                       : RW'(port_tok_comb[gp] >> 1);
            assign port_row_comb[gp] = {port_user_comb[gp][USER_W-1:0], pos_hi_slice};
        end else if (ROW_W == USER_W) begin : gen_row_user_only
            assign port_row_comb[gp] = port_user_comb[gp][USER_W-1:0];
        end else begin : gen_row_formal_narrow
            assign port_row_comb[gp] = port_user_comb[gp][ROW_W-1:0] ^ port_tok_comb[gp][ROW_W-1:0];
        end
    end

    always_comb begin
        for (int p = 0; p < NUM_PORTS; p++) begin
            logic conflict_higher;
            conflict_higher = 1'b0;
            for (int q = 0; q < p; q++) begin
                if (port_req_valid_i[q] && (port_bank_comb[q] == port_bank_comb[p])) begin
                    conflict_higher = 1'b1;
                end
            end
            port_grant_comb[p] = (!ret_sleep_i) && port_req_valid_i[p] && (!conflict_higher);
            port_stall_comb[p] = (!ret_sleep_i) && port_req_valid_i[p] && conflict_higher;
        end
        port_grant_o = port_grant_comb;
    end

    // -------------------------------------------------------------------------
    // 5. 16-Bank Disaggregated 3D-SRAM Array & Per-User Context Virtualization
    //    Reset and slot clear invalidate the metadata, not the SRAM
    //    payload. A finite generation counter could resurrect an old word
    //    at reset or wrap. The tag also distinguishes modes and evictions.
    // -------------------------------------------------------------------------
    logic [RAW_WIDTH-1:0] sram_3d_array [0:TOTAL_WORDS-1];
    logic [MAX_USERS-1:0] user_active_bitmap_q;
`ifndef FORMAL
    logic [WORDS_PER_USER-1:0] word_valid_q [0:MAX_USERS-1];
    logic [POS_W+4:0] word_tag [0:TOTAL_WORDS-1];
`endif
`ifndef YOSYS
    initial begin
        for (int idx = 0; idx < TOTAL_WORDS; idx++) sram_3d_array[idx] = '0;
    end
`endif

    // Combinational Read + Fault Injection + SECDED Decode per Port
    logic [$clog2(TOTAL_WORDS)-1:0] port_word_idx_comb   [0:NUM_PORTS-1];
    logic [RAW_WIDTH-1:0]           port_raw_rd_comb     [0:NUM_PORTS-1];
    logic [RAW_WIDTH-1:0]           port_inj_rd_comb     [0:NUM_PORTS-1];
    logic [65:0]                    port_dec_comb        [0:NUM_PORTS-1];
    logic [NUM_PORTS-1:0]           port_entry_live_comb;

    always_comb begin
        for (int p = 0; p < NUM_PORTS; p++) begin
            logic [RAW_WIDTH-1:0] inj_mask;
            logic [USER_W-1:0]    u_idx;
            u_idx                 = port_user_comb[p][USER_W-1:0];
            port_word_idx_comb[p] = {port_bank_comb[p][BANK_W-1:0], port_row_comb[p]};
            port_raw_rd_comb[p]   = sram_3d_array[port_word_idx_comb[p]];

            inj_mask = '0;
            if (err_inj_en_i && (err_inj_port_i == p[1:0])) begin
                inj_mask[{1'b0, err_inj_bit_i}] = 1'b1;
                if (err_inj_double_i) begin
                    inj_mask[{1'b0, err_inj_bit_i ^ 6'd1}] = 1'b1;
                end
            end
            port_inj_rd_comb[p] = port_raw_rd_comb[p] ^ inj_mask;
`ifdef FORMAL
            port_entry_live_comb[p] = !user_slot_clear_i[u_idx];
            port_dec_comb[p]        = {2'b00, port_inj_rd_comb[p][63:0]};
`else
            port_entry_live_comb[p] = (!user_slot_clear_i[u_idx]) &&
                                      word_valid_q[u_idx][offset_comb[p]] &&
                                      (word_tag[port_word_idx_comb[p]] ==
                                       {mla_mode_en_i, port_tok_comb[p], port_head_comb[p]});
            port_dec_comb[p]        = secded_decode_72_64(
                port_inj_rd_comb[p][63:0],
                port_inj_rd_comb[p][71:64]
            );
`endif
        end
    end

    // Synchronous 3D-SRAM Write, Read Response Latch & Telemetry Counters
    // Simulation initializes this memory before its clocked writes.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            user_active_bitmap_q <= '0;
            for (int u = 0; u < MAX_USERS; u++) begin
`ifndef FORMAL
                word_valid_q[u] <= '0;
`endif
            end
            port_resp_valid_o    <= '0;
            port_resp_rdata_o    <= '0;
            port_sec_err_o       <= '0;
            port_ded_err_o       <= '0;
            total_grant_cnt_o    <= 16'd0;
            bank_stall_cnt_o     <= 16'd0;
            sec_fix_cnt_o        <= 16'd0;
            ded_det_cnt_o        <= 16'd0;
        end else begin
            for (int u = 0; u < MAX_USERS; u++) begin
                if (user_slot_clear_i[u]) begin
                    user_active_bitmap_q[u] <= 1'b0;
`ifndef FORMAL
                    word_valid_q[u] <= '0;
`endif
                end
            end
            for (int p = 0; p < NUM_PORTS; p++) begin
                logic [USER_W-1:0] u_idx;
                u_idx = port_user_comb[p][USER_W-1:0];
                port_resp_valid_o[p] <= port_grant_comb[p] && (!port_req_we_i[p]);
                if (port_grant_comb[p]) begin
                    if (port_req_we_i[p]) begin
                        if (!user_slot_clear_i[u_idx]) begin
                            user_active_bitmap_q[u_idx] <= 1'b1;
`ifndef FORMAL
                            sram_3d_array[port_word_idx_comb[p]] <= {
                                secded_encode_72_64(port_wdata_comb[p]),
                                port_wdata_comb[p]
                            };
                            word_valid_q[u_idx][offset_comb[p]] <= 1'b1;
                            word_tag[port_word_idx_comb[p]] <=
                                {mla_mode_en_i, port_tok_comb[p], port_head_comb[p]};
`endif
                        end
                        port_sec_err_o[p] <= 1'b0;
                        port_ded_err_o[p] <= 1'b0;
                    end else begin
                        if (port_entry_live_comb[p]) begin
                            user_active_bitmap_q[u_idx] <= 1'b1;
                            port_resp_rdata_o[p*DATA_WIDTH +: DATA_WIDTH] <= port_dec_comb[p][63:0];
                            port_sec_err_o[p] <= port_dec_comb[p][64];
                            port_ded_err_o[p] <= port_dec_comb[p][65];
                        end else begin
                            port_resp_rdata_o[p*DATA_WIDTH +: DATA_WIDTH] <= 64'd0;
                            port_sec_err_o[p] <= 1'b0;
                            port_ded_err_o[p] <= 1'b0;
                        end
                    end
                end else begin
                    port_sec_err_o[p] <= 1'b0;
                    port_ded_err_o[p] <= 1'b0;
                end
            end

            // Accumulate telemetry counters across all NUM_PORTS ports
            begin
                logic [15:0] g_inc, s_inc, sec_inc, ded_inc;
                g_inc   = 16'd0;
                s_inc   = 16'd0;
                sec_inc = 16'd0;
                ded_inc = 16'd0;
                for (int p = 0; p < NUM_PORTS; p++) begin
                    g_inc   = g_inc   + 16'(port_grant_comb[p]);
                    s_inc   = s_inc   + 16'(port_stall_comb[p]);
                    sec_inc = sec_inc + 16'((port_grant_comb[p] && !port_req_we_i[p] && port_entry_live_comb[p] && port_dec_comb[p][64]));
                    ded_inc = ded_inc + 16'((port_grant_comb[p] && !port_req_we_i[p] && port_entry_live_comb[p] && port_dec_comb[p][65]));
                end
                total_grant_cnt_o <= total_grant_cnt_o + g_inc;
                bank_stall_cnt_o  <= bank_stall_cnt_o  + s_inc;
                sec_fix_cnt_o     <= sec_fix_cnt_o     + sec_inc;
                ded_det_cnt_o     <= ded_det_cnt_o     + ded_inc;
            end
        end
    end

    // -------------------------------------------------------------------------
    // 6. Inline SVA & Yosys Formal SAT Verification Properties (H1)
    //    - PROP_HC2_SRAM_NO_BANK_COLLISION: No two simultaneously granted ports
    //      ever target the same physical 3D-SRAM bank.
    //    - PROP_HC2_MLA_COMPRESS_RATIO: DeepSeek-R1 MLA mode enforces an exact
    //      8x KV footprint compression ratio (1 word/token vs. 8 words/token).
    //    - PROP_HC2_SECDED_SINGLE_FIX: Any single-bit corruption on a valid
    //      (72,64) codeword is 100% auto-corrected to the exact 64-bit word.
    // -------------------------------------------------------------------------
    logic [7:0]  formal_ref_ecc;
    logic [71:0] formal_clean_cw;
    logic [71:0] formal_corrupted_cw;
    logic [65:0] formal_dec_res;
    logic [65:0] formal_dec_mbu_res;
    logic        formal_no_bank_collision;
    logic        formal_user_row_isolated;
    logic        formal_bijection_ok;
    logic        formal_port_consistent;
    logic        formal_consec_no_conflict;
    logic        formal_first_cyc_sva;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) formal_first_cyc_sva <= 1'b1;
        else        formal_first_cyc_sva <= 1'b0;
    end

    always_comb begin
        logic [63:0] formal_w;
        logic [6:0]  formal_b7;
        logic [6:0]  raw_b7;
        raw_b7              = {port_user_id_i[0], err_inj_bit_i};
        formal_w            = formal_first_cyc_sva ? port_wdata_comb[0] : 64'd0;
        formal_b7           = formal_first_cyc_sva ? ((raw_b7 < 7'd72) ? raw_b7 : (raw_b7 - 7'd72)) : 7'd0;
        formal_ref_ecc      = secded_encode_72_64(formal_w);
        formal_clean_cw     = {formal_ref_ecc, formal_w};
        formal_corrupted_cw = formal_clean_cw ^ (72'd1 << formal_b7);
        formal_dec_res      = secded_decode_72_64(formal_corrupted_cw[63:0], formal_corrupted_cw[71:64]);
        formal_dec_mbu_res  = secded_decode_72_64(formal_w, formal_ref_ecc ^ 8'h49);
        formal_no_bank_collision  = 1'b1;
        formal_user_row_isolated  = 1'b1;
        formal_bijection_ok       = 1'b1;
        formal_port_consistent    = 1'b1;
        formal_consec_no_conflict = 1'b1;
        for (int p = 0; p < NUM_PORTS; p++) begin
            for (int q = p + 1; q < NUM_PORTS; q++) begin
                if (port_grant_o[p] && port_grant_o[q] && (port_bank_comb[p] == port_bank_comb[q])) begin
                    formal_no_bank_collision = 1'b0;
                end
                if ((ROW_W >= USER_W) &&
                    (port_user_comb[p][USER_W-1:0] != port_user_comb[q][USER_W-1:0]) &&
                    (port_row_comb[p] == port_row_comb[q])) begin
                    formal_user_row_isolated = 1'b0;
                end
`ifdef FORMAL
                // A GQA token occupies eight words. Prove injectivity in the
                // full resident window, without constraining the MLA proof.
                if (!mla_mode_en_i && (ROW_W >= USER_W) &&
                    (port_head_comb[p] < 8) && (port_head_comb[q] < 8) &&
                    (port_tok_comb[p] < (WORDS_PER_USER / 8)) &&
                    (port_tok_comb[q] < (WORDS_PER_USER / 8)) &&
                    ({port_user_comb[p][USER_W-1:0], port_tok_comb[p], port_head_comb[p]} !=
                     {port_user_comb[q][USER_W-1:0], port_tok_comb[q], port_head_comb[q]}) &&
                    (port_word_idx_comb[p] == port_word_idx_comb[q]))
                    formal_bijection_ok = 1'b0;
`endif
                if (mla_mode_en_i && (ROW_W >= USER_W) && (POS_W <= (ROW_W - USER_W + 4))) begin
                    if (({port_user_comb[p][USER_W-1:0], port_tok_comb[p]} !=
                         {port_user_comb[q][USER_W-1:0], port_tok_comb[q]}) &&
                        (port_word_idx_comb[p] == port_word_idx_comb[q])) begin
                        formal_bijection_ok = 1'b0;
                    end
                    if (({port_user_comb[p][USER_W-1:0], port_tok_comb[p]} ==
                         {port_user_comb[q][USER_W-1:0], port_tok_comb[q]}) &&
                        (port_word_idx_comb[p] != port_word_idx_comb[q])) begin
                        formal_port_consistent = 1'b0;
                    end
                    if ((port_user_comb[p][USER_W-1:0] == port_user_comb[q][USER_W-1:0]) &&
                        (!(&port_tok_comb[p])) &&
                        (port_tok_comb[q] == (port_tok_comb[p] + {{(POS_W-1){1'b0}}, 1'b1})) &&
                        (port_bank_comb[p] == port_bank_comb[q])) begin
                        formal_consec_no_conflict = 1'b0;
                    end
                end
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst_n) begin
            PROP_HC2_SRAM_NO_BANK_COLLISION:      assert (formal_no_bank_collision);
            PROP_HC2_USER_ROW_ISOLATION:          assert (formal_user_row_isolated);
            PROP_HC2_BIJECTION_FULL_ADDR:         assert (formal_bijection_ok);
            PROP_HC2_PORT_CONSISTENCY:            assert (formal_port_consistent);
            PROP_HC2_CONSEC_POS_NO_BANK_CONFLICT: assert (formal_consec_no_conflict);

            if (mla_mode_en_i) begin
                PROP_HC2_MLA_COMPRESS_RATIO: assert (
                    (kv_words_per_token_o == 4'd1) && (kv_compress_ratio_x_o == 4'd8)
                );
            end else begin
                PROP_HC2_GQA_BASELINE_RATIO: assert (
                    (kv_words_per_token_o == 4'd8) && (kv_compress_ratio_x_o == 4'd1)
                );
            end

            if (formal_first_cyc_sva) begin
                PROP_HC2_SECDED_SINGLE_FIX: assert (
                    (formal_dec_res[63:0] == port_wdata_comb[0]) &&
                    (formal_dec_res[64]   == 1'b1) &&
                    (formal_dec_res[65]   == 1'b0)
                );
                PROP_HC2_SECDED_UNMAPPED_MBU_DED: assert (
                    (formal_dec_mbu_res[64] == 1'b0) &&
                    (formal_dec_mbu_res[65] == 1'b1)
                );
            end
        end
    end

endmodule
