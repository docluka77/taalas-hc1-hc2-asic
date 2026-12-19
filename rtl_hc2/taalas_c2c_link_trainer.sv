`timescale 1ns / 1ps
// =============================================================================
// Module:      taalas_c2c_link_trainer
// Description: Commercial Chip-to-Chip (C2C) Link-Layer Controller wrapping
//              `taalas_hc2_c2c_llr_serdes_ctrl` (exact CRC-16-CCITT + Credit +
//              Go-Back-N ARQ) with a UCIe/SerDes Link Training & Retrain FSM:
//                LT_DETECT -> LT_POLLING -> LT_CONFIG -> LT_ACTIVE <-> LT_RETRAIN
//              Automatically transitions to LT_RETRAIN if consecutive CRC errors
//              exceed RETRAIN_ERR_THRESH, executes TS1/TS2 training sequence
//              handshake, and resumes lossless in-order token delivery.
// =============================================================================
module taalas_c2c_link_trainer #(
    parameter int PAYLOAD_W          = 64,
    parameter int SEQ_W              = 8,
    parameter int CRC_W              = 16,
    parameter int FRAME_W            = PAYLOAD_W + SEQ_W + CRC_W,
    parameter int REPLAY_DEPTH       = 16,
    parameter int MAX_CREDITS        = 16,
    parameter int TRAIN_LOCK_CYCLES  = 4,
    parameter int RETRAIN_ERR_THRESH = 3,
    parameter int REPLAY_TIMEOUT_CYC = 16
) (
    input  logic                 clk_i,
    input  logic                 rst_n_i,
    input  logic                 link_en_i,
    input  logic                 peer_detect_i,

    // Upstream User Flit TX
    input  logic                 tx_flit_valid_i,
    input  logic [PAYLOAD_W-1:0] tx_flit_data_i,
    output logic                 tx_flit_ready_o,

    // Downstream User Flit RX
    output logic                 rx_flit_valid_o,
    output logic [PAYLOAD_W-1:0] rx_flit_data_o,
    output logic [SEQ_W-1:0]     rx_flit_seq_o,
    input  logic                 rx_credit_return_i,

    // Physical Link TX (Training Sequence or Data Frame)
    output logic                 phy_tx_valid_o,
    output logic                 phy_tx_is_ts_o,
    output logic [FRAME_W-1:0]   phy_tx_frame_o,
    input  logic                 phy_rx_credit_ret_i,

    // Physical Link RX + Fault Injection
    input  logic                 phy_rx_valid_i,
    input  logic                 phy_rx_is_ts_i,
    input  logic [FRAME_W-1:0]   phy_rx_frame_i,
    input  logic                 link_err_inj_i,
    output logic                 phy_tx_credit_ret_o,

    // Link-Layer ACK / NACK Channel
    input  logic                 phy_rx_ack_valid_i,
    input  logic                 phy_rx_ack_nack_i,
    input  logic [SEQ_W-1:0]     phy_rx_ack_seq_i,
    output logic                 phy_tx_ack_valid_o,
    output logic                 phy_tx_ack_nack_o,
    output logic [SEQ_W-1:0]     phy_tx_ack_seq_o,

    // Link Status & Telemetry
    output logic [2:0]           lt_state_o,
    output logic                 link_up_o,
    output logic [15:0]          retrain_cnt_o,
    output logic                 replay_active_o,
    output logic                 rx_crc_err_o,
    output logic [15:0]          tx_frame_cnt_o,
    output logic [15:0]          rx_good_cnt_o,
    output logic [15:0]          llr_replay_cnt_o,
    output logic [15:0]          crc_err_cnt_o
);
    typedef enum logic [2:0] {
        LT_DETECT  = 3'd0,
        LT_POLLING = 3'd1,
        LT_CONFIG  = 3'd2,
        LT_ACTIVE  = 3'd3,
        LT_RETRAIN = 3'd4
    } lt_state_e;

    localparam logic [FRAME_W-1:0] TS1_ORDERED_SET = {{(FRAME_W-32){1'b0}}, 32'h5441_5453}; // "TATS" TS1
    localparam logic [FRAME_W-1:0] TS2_ORDERED_SET = {{(FRAME_W-32){1'b0}}, 32'h5441_4C4B}; // "TALK" TS2

    localparam int TS_CNT_W  = (TRAIN_LOCK_CYCLES > 1)  ? $clog2(TRAIN_LOCK_CYCLES)  : 1;
    localparam int ERR_CNT_W = (RETRAIN_ERR_THRESH > 1) ? $clog2(RETRAIN_ERR_THRESH) : 1;
    localparam int RPT_CNT_W = (REPLAY_TIMEOUT_CYC > 1) ? $clog2(REPLAY_TIMEOUT_CYC) : 1;

    lt_state_e               lt_q;
    logic [TS_CNT_W-1:0]     ts_lock_cnt_q;
    logic [ERR_CNT_W-1:0]    consec_crc_err_q;
    logic [15:0]             retrain_cnt_q;
    logic                    retrain_kick_q;
    logic [RPT_CNT_W-1:0]    replay_timer_q;

    // Register outgoing ACK/NACK at the PHY boundary to break zero-delay
    // cross-die combinational loops when two controllers connect back-to-back.
    logic               llr_tx_ack_valid, llr_tx_ack_nack;
    logic [SEQ_W-1:0]   llr_tx_ack_seq;
    logic               phy_tx_ack_valid_q, phy_tx_ack_nack_q;
    logic [SEQ_W-1:0]   phy_tx_ack_seq_q;

    logic                 llr_tx_ready;
    logic                 llr_c2c_tx_valid;
    logic [FRAME_W-1:0]   llr_c2c_tx_frame;
    logic                 llr_rx_crc_err;
    logic                 llr_rx_flit_valid;
    logic [$clog2(MAX_CREDITS+1)-1:0]  llr_tx_credits_unused;
    logic [$clog2(REPLAY_DEPTH+1)-1:0] llr_unacked_cnt;

    wire link_active = (lt_q == LT_ACTIVE);
    wire rx_ts1_hit  = phy_rx_valid_i && phy_rx_is_ts_i && (phy_rx_frame_i == TS1_ORDERED_SET);
    wire rx_ts2_hit  = phy_rx_valid_i && phy_rx_is_ts_i && (phy_rx_frame_i == TS2_ORDERED_SET);
    wire peer_req_retrain = phy_rx_valid_i && phy_rx_is_ts_i && (phy_rx_frame_i == TS1_ORDERED_SET) && link_active;
    wire _unused_tx_credits = &{1'b0, llr_tx_credits_unused};

    // Gate user TX & data RX strictly while link is in LT_ACTIVE (and not kicking post-retrain replay)
    assign tx_flit_ready_o = link_active && !retrain_kick_q && llr_tx_ready;

    wire llr_ack_valid_drv = retrain_kick_q ? (llr_unacked_cnt > '0) : (link_active && phy_rx_ack_valid_i);
    wire llr_ack_nack_drv  = retrain_kick_q ? 1'b1                   : phy_rx_ack_nack_i;

    taalas_hc2_c2c_llr_serdes_ctrl #(
        .PAYLOAD_W    (PAYLOAD_W),
        .SEQ_W        (SEQ_W),
        .CRC_W        (CRC_W),
        .FRAME_W      (FRAME_W),
        .REPLAY_DEPTH (REPLAY_DEPTH),
        .MAX_CREDITS  (MAX_CREDITS)
    ) u_llr (
        .clk                 (clk_i),
        .rst_n               (rst_n_i),
        .tx_flit_valid_i     (link_active && !retrain_kick_q && tx_flit_valid_i),
        .tx_flit_data_i      (tx_flit_data_i),
        .tx_flit_ready_o     (llr_tx_ready),
        .rx_flit_valid_o     (llr_rx_flit_valid),
        .rx_flit_data_o      (rx_flit_data_o),
        .rx_flit_seq_o       (rx_flit_seq_o),
        .rx_credit_return_i  (rx_credit_return_i),
        .c2c_tx_valid_o      (llr_c2c_tx_valid),
        .c2c_tx_frame_o      (llr_c2c_tx_frame),
        .c2c_rx_credit_ret_i (phy_rx_credit_ret_i),
        .c2c_rx_valid_i      (link_active && phy_rx_valid_i && !phy_rx_is_ts_i),
        .c2c_rx_frame_i      (phy_rx_frame_i),
        .link_err_inj_i      (link_err_inj_i),
        .c2c_tx_credit_ret_o (phy_tx_credit_ret_o),
        .c2c_rx_ack_valid_i  (llr_ack_valid_drv),
        .c2c_rx_ack_nack_i   (llr_ack_nack_drv),
        .c2c_rx_ack_seq_i    (phy_rx_ack_seq_i),
        .c2c_tx_ack_valid_o  (llr_tx_ack_valid),
        .c2c_tx_ack_nack_o   (llr_tx_ack_nack),
        .c2c_tx_ack_seq_o    (llr_tx_ack_seq),
        .replay_active_o     (replay_active_o),
        .rx_crc_err_o        (llr_rx_crc_err),
        .tx_credits_avail_o  (llr_tx_credits_unused),
        .unacked_cnt_o       (llr_unacked_cnt),
        .tx_frame_cnt_o      (tx_frame_cnt_o),
        .rx_good_cnt_o       (rx_good_cnt_o),
        .llr_replay_cnt_o    (llr_replay_cnt_o),
        .crc_err_cnt_o       (crc_err_cnt_o)
    );

    assign phy_tx_ack_valid_o = phy_tx_ack_valid_q;
    assign phy_tx_ack_nack_o  = phy_tx_ack_nack_q;
    assign phy_tx_ack_seq_o   = phy_tx_ack_seq_q;
    assign rx_flit_valid_o    = llr_rx_flit_valid;
    assign rx_crc_err_o       = llr_rx_crc_err;

    always_comb begin
        phy_tx_valid_o = 1'b0;
        phy_tx_is_ts_o = 1'b0;
        phy_tx_frame_o = '0;
        case (lt_q)
            LT_POLLING, LT_RETRAIN: begin
                phy_tx_valid_o = 1'b1;
                phy_tx_is_ts_o = 1'b1;
                phy_tx_frame_o = TS1_ORDERED_SET;
            end
            LT_CONFIG: begin
                phy_tx_valid_o = 1'b1;
                phy_tx_is_ts_o = 1'b1;
                phy_tx_frame_o = TS2_ORDERED_SET;
            end
            LT_ACTIVE: begin
                phy_tx_valid_o = llr_c2c_tx_valid;
                phy_tx_is_ts_o = 1'b0;
                phy_tx_frame_o = llr_c2c_tx_frame;
            end
            default: ;
        endcase
    end

    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            lt_q               <= LT_DETECT;
            ts_lock_cnt_q      <= '0;
            consec_crc_err_q   <= '0;
            retrain_cnt_q      <= 16'd0;
            retrain_kick_q     <= 1'b0;
            replay_timer_q     <= '0;
            phy_tx_ack_valid_q <= 1'b0;
            phy_tx_ack_nack_q  <= 1'b0;
            phy_tx_ack_seq_q   <= '0;
        end else if (!link_en_i) begin
            lt_q               <= LT_DETECT;
            ts_lock_cnt_q      <= '0;
            consec_crc_err_q   <= '0;
            retrain_kick_q     <= 1'b0;
            replay_timer_q     <= '0;
            phy_tx_ack_valid_q <= 1'b0;
            phy_tx_ack_nack_q  <= 1'b0;
            phy_tx_ack_seq_q   <= '0;
        end else begin
            retrain_kick_q     <= 1'b0;
            phy_tx_ack_valid_q <= link_active && llr_tx_ack_valid;
            phy_tx_ack_nack_q  <= llr_tx_ack_nack;
            phy_tx_ack_seq_q   <= llr_tx_ack_seq;

            // PCIe/UCIe Replay Timeout Timer: guarantees liveness if an ACK is lost
            if (!link_active || (llr_unacked_cnt == '0) || replay_active_o || phy_rx_ack_valid_i) begin
                replay_timer_q <= '0;
            end else if (replay_timer_q >= RPT_CNT_W'(REPLAY_TIMEOUT_CYC - 1)) begin
                replay_timer_q <= '0;
                retrain_kick_q <= 1'b1;
            end else begin
                replay_timer_q <= replay_timer_q + RPT_CNT_W'(1);
            end

            case (lt_q)
                LT_DETECT: begin
                    ts_lock_cnt_q <= '0;
                    if (peer_detect_i) lt_q <= LT_POLLING;
                end
                LT_POLLING: begin
                    if (rx_ts1_hit || rx_ts2_hit) begin
                        if (ts_lock_cnt_q >= TS_CNT_W'(TRAIN_LOCK_CYCLES - 1)) begin
                            ts_lock_cnt_q <= '0;
                            lt_q          <= LT_CONFIG;
                        end else begin
                            ts_lock_cnt_q <= ts_lock_cnt_q + TS_CNT_W'(1);
                        end
                    end else begin
                        ts_lock_cnt_q <= '0;
                    end
                end
                LT_CONFIG: begin
                    if (rx_ts2_hit) begin
                        if (ts_lock_cnt_q >= TS_CNT_W'(TRAIN_LOCK_CYCLES - 1)) begin
                            ts_lock_cnt_q    <= '0;
                            consec_crc_err_q <= '0;
                            lt_q             <= LT_ACTIVE;
                            if (retrain_cnt_q > 16'd0) retrain_kick_q <= 1'b1;
                        end else begin
                            ts_lock_cnt_q <= ts_lock_cnt_q + TS_CNT_W'(1);
                        end
                    end
                end
                LT_ACTIVE: begin
                    if (peer_req_retrain) begin
                        lt_q             <= LT_RETRAIN;
                        ts_lock_cnt_q    <= '0;
                        consec_crc_err_q <= '0;
                        retrain_cnt_q    <= retrain_cnt_q + 16'd1;
                    end else if (llr_rx_crc_err) begin
                        if (consec_crc_err_q >= ERR_CNT_W'(RETRAIN_ERR_THRESH - 1)) begin
                            lt_q             <= LT_RETRAIN;
                            ts_lock_cnt_q    <= '0;
                            consec_crc_err_q <= '0;
                            retrain_cnt_q    <= retrain_cnt_q + 16'd1;
                        end else begin
                            consec_crc_err_q <= consec_crc_err_q + ERR_CNT_W'(1);
                        end
                    end else if (llr_rx_flit_valid) begin
                        consec_crc_err_q <= '0;
                    end
                end
                LT_RETRAIN: begin
                    if (rx_ts1_hit || rx_ts2_hit) begin
                        if (ts_lock_cnt_q >= TS_CNT_W'(TRAIN_LOCK_CYCLES - 1)) begin
                            ts_lock_cnt_q <= '0;
                            lt_q          <= LT_CONFIG;
                        end else begin
                            ts_lock_cnt_q <= ts_lock_cnt_q + TS_CNT_W'(1);
                        end
                    end
                end
                default: lt_q <= LT_DETECT;
            endcase
        end
    end

    assign lt_state_o    = lt_q;
    assign link_up_o     = link_active;
    assign retrain_cnt_o = retrain_cnt_q;
endmodule
