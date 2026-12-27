`timescale 1ns / 1ps
// =============================================================================
// Module:      taalas_sram_mbist_ctrl
// Description: Production 6-Element March C- + Bit-Mask SRAM MBIST Controller
//              directly driving IHP SG13G2 `RM_IHPSG13_1P_*_bm_bist` hardware
//              BIST ports (A_BIST_EN/MEN/WEN/REN/ADDR/DIN/BM) across NUM_BANKS.
//
// March C- Algorithm (detects Stuck-At, Transition, Address-Decoder, Coupling):
//   M0: up   (w0)            [BG0 = 0x0000 or 0x5555 checkerboard]
//   M1: up   (r0, w1)        [BG1 = ~BG0]
//   M2: up   (r1, w0)
//   M3: down (r0, w1)
//   M4: down (r1, w0)
//   M5: down (r0)
//   M6: bit-mask verification (write partial mask 0x00FF -> verify upper byte preserved)
// =============================================================================
module taalas_sram_mbist_ctrl #(
    parameter int NUM_BANKS = 4,
    parameter int ADDR_W    = 12,
    parameter int DATA_W    = 16,
    localparam int BANK_W   = (NUM_BANKS > 1) ? $clog2(NUM_BANKS) : 1
) (
    input  logic                        clk_i,
    input  logic                        rst_n_i,

    // Control interface
    input  logic                        start_i,
    input  logic                        checkerboard_i,
    input  logic [ADDR_W-1:0]           max_addr_i,   // 0 => full depth ((1<<ADDR_W)-1)

    // Broadcast + per-bank SRAM hardware BIST port signals
    output logic                        bist_en_o,
    output logic [NUM_BANKS-1:0]        bist_men_o,
    output logic                        bist_wen_o,
    output logic                        bist_ren_o,
    output logic [ADDR_W-1:0]           bist_addr_o,
    output logic [DATA_W-1:0]           bist_din_o,
    output logic [DATA_W-1:0]           bist_bm_o,
    input  logic [NUM_BANKS*DATA_W-1:0] sram_dout_flat_i,

    // Diagnostic & Pass/Fail signature outputs
    output logic                        running_o,
    output logic                        done_o,
    output logic                        pass_o,
    output logic                        fail_o,
    output logic [2:0]                  fail_stage_o,
    output logic [3:0]                  fail_bank_o,
    output logic [ADDR_W-1:0]           fail_addr_o,
    output logic [DATA_W-1:0]           fail_exp_o,
    output logic [DATA_W-1:0]           fail_obs_o,
    output logic [8:0]                  fail_cnt_o
);
    typedef enum logic [3:0] {
        ST_IDLE      = 4'd0,
        ST_M0_WR     = 4'd1,
        ST_M1_RD     = 4'd2,
        ST_M1_CMP_WR = 4'd3,
        ST_M2_RD     = 4'd4,
        ST_M2_CMP_WR = 4'd5,
        ST_M3_RD     = 4'd6,
        ST_M3_CMP_WR = 4'd7,
        ST_M4_RD     = 4'd8,
        ST_M4_CMP_WR = 4'd9,
        ST_M5_RD     = 4'd10,
        ST_M5_CMP    = 4'd11,
        ST_M6_BM_WR0 = 4'd12,
        ST_M6_BM_WR1 = 4'd13,
        ST_M6_BM_RD  = 4'd14,
        ST_M6_BM_CMP = 4'd15
    } state_e;

    state_e state_q;
    logic [BANK_W-1:0] bank_q;
    logic [ADDR_W-1:0] addr_q;
    logic [ADDR_W-1:0] last_addr_q;
    logic              cb_q;
    logic              done_q, fail_q;
    logic [2:0]        fail_stage_q;
    logic [3:0]        fail_bank_q;
    logic [ADDR_W-1:0] fail_addr_q;
    logic [DATA_W-1:0] fail_exp_q, fail_obs_q;
    logic [8:0]        fail_cnt_q;

    localparam logic [DATA_W-1:0] PAT_ZERO = '0;
    localparam logic [DATA_W-1:0] PAT_ONE  = {DATA_W{1'b1}};
    localparam logic [DATA_W-1:0] PAT_CB0  = {(DATA_W/2){2'b01}};
    localparam logic [DATA_W-1:0] PAT_CB1  = {(DATA_W/2){2'b10}};
    localparam logic [DATA_W-1:0] BM_ALL   = {DATA_W{1'b1}};
    localparam logic [DATA_W-1:0] BM_HALF  = {{(DATA_W/2){1'b0}}, {(DATA_W/2){1'b1}}};
    localparam logic [DATA_W-1:0] PAT_BM_EXP = {{(DATA_W/2){1'b1}}, {(DATA_W/2){1'b0}}};

    wire [DATA_W-1:0] bg0 = cb_q ? (addr_q[0] ? PAT_CB1 : PAT_CB0) : PAT_ZERO;
    wire [DATA_W-1:0] bg1 = ~bg0;

    // Explicit leading zero keeps unsigned indices positive in slang RTLIL.
    wire [DATA_W-1:0] obs_word = sram_dout_flat_i[int'({1'b0, bank_q}) * DATA_W +: DATA_W];

    // Combinational SRAM BIST port driving
    always_comb begin
        bist_en_o   = (state_q != ST_IDLE);
        bist_men_o  = '0;
        bist_wen_o  = 1'b0;
        bist_ren_o  = 1'b0;
        bist_addr_o = addr_q;
        bist_din_o  = bg0;
        bist_bm_o   = BM_ALL;

        if (state_q != ST_IDLE) begin
            case (state_q)
                ST_M0_WR: begin
                    bist_men_o[bank_q] = 1'b1;
                    bist_wen_o         = 1'b1;
                    bist_din_o         = bg0;
                end
                ST_M1_RD, ST_M2_RD, ST_M3_RD, ST_M4_RD, ST_M5_RD, ST_M6_BM_RD: begin
                    bist_men_o[bank_q] = 1'b1;
                    bist_ren_o         = 1'b1;
                end
                ST_M1_CMP_WR, ST_M3_CMP_WR: begin
                    bist_men_o[bank_q] = 1'b1;
                    bist_wen_o         = 1'b1;
                    bist_din_o         = bg1;
                end
                ST_M2_CMP_WR, ST_M4_CMP_WR: begin
                    bist_men_o[bank_q] = 1'b1;
                    bist_wen_o         = 1'b1;
                    bist_din_o         = bg0;
                end
                ST_M6_BM_WR0: begin
                    bist_men_o[bank_q] = 1'b1;
                    bist_wen_o         = 1'b1;
                    bist_din_o         = PAT_ONE;
                    bist_bm_o          = BM_ALL;
                end
                ST_M6_BM_WR1: begin
                    bist_men_o[bank_q] = 1'b1;
                    bist_wen_o         = 1'b1;
                    bist_din_o         = PAT_ZERO;
                    bist_bm_o          = BM_HALF;
                end
                default: begin
                    bist_men_o = '0;
                end
            endcase
        end
    end

    logic              do_cmp;
    logic [DATA_W-1:0] cmp_exp;
    logic [2:0]        cmp_stage;

    always_comb begin
        do_cmp    = 1'b0;
        cmp_exp   = bg0;
        cmp_stage = 3'd0;
        case (state_q)
            ST_M1_CMP_WR: begin do_cmp = 1'b1; cmp_exp = bg0;        cmp_stage = 3'd1; end
            ST_M2_CMP_WR: begin do_cmp = 1'b1; cmp_exp = bg1;        cmp_stage = 3'd2; end
            ST_M3_CMP_WR: begin do_cmp = 1'b1; cmp_exp = bg0;        cmp_stage = 3'd3; end
            ST_M4_CMP_WR: begin do_cmp = 1'b1; cmp_exp = bg1;        cmp_stage = 3'd4; end
            ST_M5_CMP:    begin do_cmp = 1'b1; cmp_exp = bg0;        cmp_stage = 3'd5; end
            ST_M6_BM_CMP: begin do_cmp = 1'b1; cmp_exp = PAT_BM_EXP; cmp_stage = 3'd6; end
            default: ;
        endcase
    end

    wire cmp_mismatch = do_cmp && (obs_word != cmp_exp);

    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            state_q      <= ST_IDLE;
            bank_q       <= '0;
            addr_q       <= '0;
            last_addr_q  <= {ADDR_W{1'b1}};
            cb_q         <= 1'b0;
            done_q       <= 1'b0;
            fail_q       <= 1'b0;
            fail_stage_q <= 3'd0;
            fail_bank_q  <= 4'd0;
            fail_addr_q  <= '0;
            fail_exp_q   <= '0;
            fail_obs_q   <= '0;
            fail_cnt_q   <= 9'd0;
        end else begin
            if (cmp_mismatch) begin
                if (!fail_q) begin
                    fail_stage_q <= cmp_stage;
                    fail_bank_q  <= 4'(bank_q);
                    fail_addr_q  <= addr_q;
                    fail_exp_q   <= cmp_exp;
                    fail_obs_q   <= obs_word;
                end
                fail_q <= 1'b1;
                if (fail_cnt_q != 9'h1FF) fail_cnt_q <= fail_cnt_q + 9'd1;
            end

            case (state_q)
                ST_IDLE: begin
                    if (start_i) begin
                        bank_q       <= '0;
                        addr_q       <= '0;
                        last_addr_q  <= (max_addr_i == '0) ? {ADDR_W{1'b1}} : max_addr_i;
                        cb_q         <= checkerboard_i;
                        done_q       <= 1'b0;
                        fail_q       <= 1'b0;
                        fail_stage_q <= 3'd0;
                        fail_bank_q  <= 4'd0;
                        fail_addr_q  <= '0;
                        fail_exp_q   <= '0;
                        fail_obs_q   <= '0;
                        fail_cnt_q   <= 9'd0;
                        state_q      <= ST_M0_WR;
                    end
                end
                ST_M0_WR: begin
                    if (addr_q == last_addr_q) begin
                        addr_q  <= '0;
                        state_q <= ST_M1_RD;
                    end else begin
                        addr_q <= addr_q + 1'b1;
                    end
                end
                ST_M1_RD: state_q <= ST_M1_CMP_WR;
                ST_M1_CMP_WR: begin
                    if (addr_q == last_addr_q) begin
                        addr_q  <= '0;
                        state_q <= ST_M2_RD;
                    end else begin
                        addr_q  <= addr_q + 1'b1;
                        state_q <= ST_M1_RD;
                    end
                end
                ST_M2_RD: state_q <= ST_M2_CMP_WR;
                ST_M2_CMP_WR: begin
                    if (addr_q == last_addr_q) begin
                        addr_q  <= last_addr_q;
                        state_q <= ST_M3_RD;
                    end else begin
                        addr_q  <= addr_q + 1'b1;
                        state_q <= ST_M2_RD;
                    end
                end
                ST_M3_RD: state_q <= ST_M3_CMP_WR;
                ST_M3_CMP_WR: begin
                    if (addr_q == '0) begin
                        addr_q  <= last_addr_q;
                        state_q <= ST_M4_RD;
                    end else begin
                        addr_q  <= addr_q - 1'b1;
                        state_q <= ST_M3_RD;
                    end
                end
                ST_M4_RD: state_q <= ST_M4_CMP_WR;
                ST_M4_CMP_WR: begin
                    if (addr_q == '0) begin
                        addr_q  <= last_addr_q;
                        state_q <= ST_M5_RD;
                    end else begin
                        addr_q  <= addr_q - 1'b1;
                        state_q <= ST_M4_RD;
                    end
                end
                ST_M5_RD: state_q <= ST_M5_CMP;
                ST_M5_CMP: begin
                    if (addr_q == '0) begin
                        addr_q  <= '0;
                        state_q <= ST_M6_BM_WR0;
                    end else begin
                        addr_q  <= addr_q - 1'b1;
                        state_q <= ST_M5_RD;
                    end
                end
                ST_M6_BM_WR0: state_q <= ST_M6_BM_WR1;
                ST_M6_BM_WR1: state_q <= ST_M6_BM_RD;
                ST_M6_BM_RD:  state_q <= ST_M6_BM_CMP;
                ST_M6_BM_CMP: begin
                    if (int'({1'b0, bank_q}) == NUM_BANKS - 1) begin
                        done_q  <= 1'b1;
                        state_q <= ST_IDLE;
                    end else begin
                        bank_q  <= bank_q + 1'b1;
                        addr_q  <= '0;
                        state_q <= ST_M0_WR;
                    end
                end
                default: state_q <= ST_IDLE;
            endcase
        end
    end

    assign running_o    = (state_q != ST_IDLE);
    assign done_o       = done_q;
    assign pass_o       = done_q && !fail_q;
    assign fail_o       = fail_q;
    assign fail_stage_o = fail_stage_q;
    assign fail_bank_o  = fail_bank_q;
    assign fail_addr_o  = fail_addr_q;
    assign fail_exp_o   = fail_exp_q;
    assign fail_obs_o   = fail_obs_q;
    assign fail_cnt_o   = fail_cnt_q;
endmodule
