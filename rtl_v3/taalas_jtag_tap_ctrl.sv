`timescale 1ns / 1ps
// =============================================================================
// Module:      taalas_jtag_tap_ctrl
// Description: Standard IEEE 1149.1 16-State JTAG TAP Controller (5-bit IR)
//              with clock-domain-safe toggle-handshake bridges into core_clk
//              for Silicon Bring-Up (IDCODE, BYPASS, MBIST_CTRL, CSR_ACCESS,
//              DEBUG_STATUS).
// =============================================================================
module taalas_jtag_tap_ctrl #(
    parameter logic [31:0] IDCODE_VAL = 32'h154A_154B
) (
    // IEEE 1149.1 JTAG Pins (TCK clock domain)
    input  logic        tck_i,
    input  logic        trst_n_i,
    input  logic        tms_i,
    input  logic        tdi_i,
    output logic        tdo_o,
    output logic        tdo_oe_o,

    // Core clock domain interface (CDC-synchronized internally)
    input  logic        core_clk_i,
    input  logic        core_rst_n_i,

    // MBIST control/status bridge in core_clk domain
    output logic        mbist_start_pulse_o,
    output logic        mbist_cb_o,
    output logic [11:0] mbist_max_addr_o,
    input  logic [31:0] mbist_status_i,

    // Debug CSR access bridge in core_clk domain (single-cycle req/ack)
    output logic        dbg_csr_req_o,
    output logic        dbg_csr_we_o,
    output logic [15:0] dbg_csr_addr_o,
    output logic [31:0] dbg_csr_wdata_o,
    input  logic        dbg_csr_ack_i,
    input  logic [31:0] dbg_csr_rdata_i,

    // Live debug status telemetry (quasi-static / CDC sampled)
    input  logic [31:0] debug_status_i
);
    // IEEE 1149.1 16-State TAP FSM
    typedef enum logic [3:0] {
        TLR        = 4'd0,
        RTI        = 4'd1,
        SEL_DR     = 4'd2,
        CAP_DR     = 4'd3,
        SHF_DR     = 4'd4,
        EX1_DR     = 4'd5,
        PAU_DR     = 4'd6,
        EX2_DR     = 4'd7,
        UPD_DR     = 4'd8,
        SEL_IR     = 4'd9,
        CAP_IR     = 4'd10,
        SHF_IR     = 4'd11,
        EX1_IR     = 4'd12,
        PAU_IR     = 4'd13,
        EX2_IR     = 4'd14,
        UPD_IR     = 4'd15
    } tap_state_e;

    localparam logic [4:0] IR_EXTEST     = 5'h00;
    localparam logic [4:0] IR_IDCODE     = 5'h01;
    localparam logic [4:0] IR_MBIST_CTRL = 5'h02;
    localparam logic [4:0] IR_CSR_ACCESS = 5'h03;
    localparam logic [4:0] IR_DEBUG_STAT = 5'h04;
    localparam logic [4:0] IR_BYPASS     = 5'h1F;

    tap_state_e tap_q, tap_next;
    logic [4:0]  ir_shift_q, ir_hold_q;
    logic [31:0] dr32_shift_q;
    logic [49:0] csr_shift_q;   // {we[49], addr[48:33], data[32:1], busy_ack[0]}
    logic        bypass_q;

    // CDC toggle handshake registers (TCK -> Core)
    logic        mbist_tog_tck_q;
    logic        mbist_cb_tck_q;
    logic [11:0] mbist_max_tck_q;

    logic        csr_req_tog_tck_q;
    logic        csr_we_tck_q;
    logic [15:0] csr_addr_tck_q;
    logic [31:0] csr_wdata_tck_q;

    // CDC return registers (Core -> TCK)
    logic        csr_ack_tog_core_q;
    logic [31:0] csr_rdata_core_q;
    (* ASYNC_REG = "TRUE" *) logic [2:0] csr_ack_sync_tck_q;
    logic        csr_pending_tck_q;

    // Next-state decode per IEEE 1149.1 Figure 6-1
    always_comb begin
        case (tap_q)
            TLR:    tap_next = tms_i ? TLR    : RTI;
            RTI:    tap_next = tms_i ? SEL_DR : RTI;
            SEL_DR: tap_next = tms_i ? SEL_IR : CAP_DR;
            CAP_DR: tap_next = tms_i ? EX1_DR : SHF_DR;
            SHF_DR: tap_next = tms_i ? EX1_DR : SHF_DR;
            EX1_DR: tap_next = tms_i ? UPD_DR : PAU_DR;
            PAU_DR: tap_next = tms_i ? EX2_DR : PAU_DR;
            EX2_DR: tap_next = tms_i ? UPD_DR : SHF_DR;
            UPD_DR: tap_next = tms_i ? SEL_DR : RTI;
            SEL_IR: tap_next = tms_i ? TLR    : CAP_IR;
            CAP_IR: tap_next = tms_i ? EX1_IR : SHF_IR;
            SHF_IR: tap_next = tms_i ? EX1_IR : SHF_IR;
            EX1_IR: tap_next = tms_i ? UPD_IR : PAU_IR;
            PAU_IR: tap_next = tms_i ? EX2_IR : PAU_IR;
            EX2_IR: tap_next = tms_i ? UPD_IR : SHF_IR;
            UPD_IR: tap_next = tms_i ? SEL_DR : RTI;
            default: tap_next = TLR;
        endcase
    end

    always_ff @(posedge tck_i or negedge trst_n_i) begin
        if (!trst_n_i) begin
            tap_q              <= TLR;
            ir_shift_q         <= 5'b00001;
            ir_hold_q          <= IR_IDCODE;
            dr32_shift_q       <= IDCODE_VAL;
            csr_shift_q        <= '0;
            bypass_q           <= 1'b0;
            mbist_tog_tck_q    <= 1'b0;
            mbist_cb_tck_q     <= 1'b0;
            mbist_max_tck_q    <= 12'd0;
            csr_req_tog_tck_q  <= 1'b0;
            csr_we_tck_q       <= 1'b0;
            csr_addr_tck_q     <= 16'd0;
            csr_wdata_tck_q    <= 32'd0;
            csr_ack_sync_tck_q <= 3'b000;
            csr_pending_tck_q  <= 1'b0;
        end else begin
            tap_q <= tap_next;
            csr_ack_sync_tck_q <= {csr_ack_sync_tck_q[1:0], csr_ack_tog_core_q};
            if (csr_ack_sync_tck_q[2] != csr_ack_sync_tck_q[1]) begin
                csr_pending_tck_q <= 1'b0;
            end

            if (tap_q == TLR) begin
                ir_hold_q <= IR_IDCODE;
            end

            // IR Capture / Shift / Update
            if (tap_q == CAP_IR) begin
                ir_shift_q <= 5'b00001; // IEEE 1149.1 requires LSBs = 2'b01
            end else if (tap_q == SHF_IR) begin
                ir_shift_q <= {tdi_i, ir_shift_q[4:1]};
            end else if (tap_q == UPD_IR) begin
                ir_hold_q <= ir_shift_q;
            end

            // DR Capture / Shift / Update
            if (tap_q == CAP_DR) begin
                case (ir_hold_q)
                    IR_IDCODE:     dr32_shift_q <= IDCODE_VAL;
                    IR_MBIST_CTRL: dr32_shift_q <= mbist_status_i;
                    IR_DEBUG_STAT: dr32_shift_q <= debug_status_i;
                    IR_CSR_ACCESS:       csr_shift_q  <= {csr_we_tck_q, csr_addr_tck_q, csr_rdata_core_q, !csr_pending_tck_q};
                    IR_EXTEST, IR_BYPASS: bypass_q    <= 1'b0;
                    default:             bypass_q     <= 1'b0;
                endcase
            end else if (tap_q == SHF_DR) begin
                case (ir_hold_q)
                    IR_IDCODE, IR_MBIST_CTRL, IR_DEBUG_STAT:
                        dr32_shift_q <= {tdi_i, dr32_shift_q[31:1]};
                    IR_CSR_ACCESS:
                        csr_shift_q  <= {tdi_i, csr_shift_q[49:1]};
                    IR_EXTEST, IR_BYPASS:
                        bypass_q     <= tdi_i;
                    default:
                        bypass_q     <= tdi_i;
                endcase
            end else if (tap_q == UPD_DR) begin
                if (ir_hold_q == IR_MBIST_CTRL && dr32_shift_q[0]) begin
                    mbist_cb_tck_q  <= dr32_shift_q[1];
                    mbist_max_tck_q <= dr32_shift_q[15:4];
                    mbist_tog_tck_q <= ~mbist_tog_tck_q;
                end else if (ir_hold_q == IR_CSR_ACCESS && !csr_pending_tck_q) begin
                    csr_we_tck_q      <= csr_shift_q[49];
                    csr_addr_tck_q    <= csr_shift_q[48:33];
                    csr_wdata_tck_q   <= csr_shift_q[32:1];
                    csr_req_tog_tck_q <= ~csr_req_tog_tck_q;
                    csr_pending_tck_q <= 1'b1;
                end
            end
        end
    end

    // TDO updates on negedge TCK per IEEE 1149.1
    logic tdo_next;
    always_comb begin
        if (tap_q == SHF_IR) begin
            tdo_next = ir_shift_q[0];
        end else if (tap_q == SHF_DR) begin
            case (ir_hold_q)
                IR_IDCODE, IR_MBIST_CTRL, IR_DEBUG_STAT: tdo_next = dr32_shift_q[0];
                IR_CSR_ACCESS:                           tdo_next = csr_shift_q[0];
                default:                                 tdo_next = bypass_q;
            endcase
        end else begin
            tdo_next = 1'b0;
        end
    end

    always_ff @(negedge tck_i or negedge trst_n_i) begin
        if (!trst_n_i) begin
            tdo_o    <= 1'b0;
            tdo_oe_o <= 1'b0;
        end else begin
            tdo_o    <= tdo_next;
            tdo_oe_o <= (tap_q == SHF_IR) || (tap_q == SHF_DR);
        end
    end

    // -------------------------------------------------------------------------
    // Core Clock Domain CDC Synchronizers for JTAG Commands
    // -------------------------------------------------------------------------
    (* ASYNC_REG = "TRUE" *) logic [2:0] mbist_tog_sync_q;
    (* ASYNC_REG = "TRUE" *) logic [2:0] csr_tog_sync_q;
    logic csr_busy_core_q;

    always_ff @(posedge core_clk_i or negedge core_rst_n_i) begin
        if (!core_rst_n_i) begin
            mbist_tog_sync_q   <= 3'b000;
            mbist_start_pulse_o <= 1'b0;
            mbist_cb_o         <= 1'b0;
            mbist_max_addr_o   <= 12'd0;
            csr_tog_sync_q     <= 3'b000;
            dbg_csr_req_o      <= 1'b0;
            dbg_csr_we_o       <= 1'b0;
            dbg_csr_addr_o     <= 16'd0;
            dbg_csr_wdata_o    <= 32'd0;
            csr_busy_core_q    <= 1'b0;
            csr_ack_tog_core_q <= 1'b0;
            csr_rdata_core_q   <= 32'd0;
        end else begin
            mbist_tog_sync_q    <= {mbist_tog_sync_q[1:0], mbist_tog_tck_q};
            mbist_start_pulse_o <= (mbist_tog_sync_q[2] != mbist_tog_sync_q[1]);
            if (mbist_tog_sync_q[2] != mbist_tog_sync_q[1]) begin
                mbist_cb_o       <= mbist_cb_tck_q;
                mbist_max_addr_o <= mbist_max_tck_q;
            end

            csr_tog_sync_q <= {csr_tog_sync_q[1:0], csr_req_tog_tck_q};
            if (!csr_busy_core_q && (csr_tog_sync_q[2] != csr_tog_sync_q[1])) begin
                dbg_csr_req_o   <= 1'b1;
                dbg_csr_we_o    <= csr_we_tck_q;
                dbg_csr_addr_o  <= csr_addr_tck_q;
                dbg_csr_wdata_o <= csr_wdata_tck_q;
                csr_busy_core_q <= 1'b1;
            end else if (csr_busy_core_q && dbg_csr_ack_i) begin
                dbg_csr_req_o      <= 1'b0;
                csr_busy_core_q    <= 1'b0;
                csr_rdata_core_q   <= dbg_csr_rdata_i;
                csr_ack_tog_core_q <= ~csr_ack_tog_core_q;
            end
        end
    end
endmodule
