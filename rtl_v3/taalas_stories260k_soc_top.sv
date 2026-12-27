`timescale 1ns / 1ps
// =============================================================================
// Module:      taalas_stories260k_soc_top
// Description: Commercial-Grade Taalas Stories260K SoC Top-Level uniting:
//   1. Three true asynchronous clock domains:
//        - host_clk_i : AXI4-Lite CSR/IRQ/DMA control plane (ARM IHI 0022E)
//        - core_clk_i : Stories260K real-model inference engine + CRC-32 +
//                       SECDED ECC + Watchdog + March C- SRAM MBIST
//        - jtag_tck_i : IEEE 1149.1 16-state JTAG TAP (IDCODE/BYPASS/MBIST/CSR)
//   2. Glitch-free Async-Assert / Sync-Deassert reset synchronizers with DFT
//      scan-mode bypass (`dft_rst_bypass_i`).
//   3. Dual-clock Gray-coded Asynchronous CDC FIFOs for DMA weights, Commands,
//      Token Ingress, Token Egress, and optional full-vocabulary Logits.
//   4. Hardware IEEE 802.3 CRC-32 weight image integrity checker + dual-lane
//      (72,64) SECDED ECC datapath protection with SBE correction, DBE IRQ,
//      fault address/syndrome logging, and production fault-injection hooks.
//   5. Production 6-element March C- + Bit-Mask SRAM MBIST controller directly
//      driving real IHP SG13G2 `RM_IHPSG13_1P_4096x16_c3_bm_bist` A_BIST_* pins.
//   6. Hardware Watchdog Timer for hang detection and automatic glitch-free
//      soft-reset recovery with sticky telemetry and IRQ reporting.
// =============================================================================
module taalas_stories260k_soc_top #(
    parameter int MAC_ROWS         = 4,
    parameter int HEAD_BITS        = 10,
    parameter bit OPT_SQRT_RADIX4  = 1'b1,
    parameter bit OPT_KV_ECC       = 1'b1,
    parameter int MBIST_NUM_BANKS  = 4,
    parameter int MBIST_ADDR_W     = 12,
    parameter logic [31:0] CHIP_ID_VAL = 32'h5441_2601,
    parameter logic [31:0] JTAG_IDCODE = 32'h154A_154B
) (
    // Asynchronous Host Clock & Reset Domain
    input  logic         host_clk_i,
    input  logic         host_rst_n_i,

    // Asynchronous Core Compute Clock & Reset Domain
    input  logic         core_clk_i,
    input  logic         core_rst_n_i,

    // DFT Test Mode & Scan-Enable Controls
    input  logic         dft_rst_bypass_i,
    input  logic         dft_scan_en_i,

    // IEEE 1149.1 JTAG TAP Pins (Independent TCK Domain)
    input  logic         jtag_tck_i,
    input  logic         jtag_trst_n_i,
    input  logic         jtag_tms_i,
    input  logic         jtag_tdi_i,
    output logic         jtag_tdo_o,
    output logic         jtag_tdo_oe_o,

    // Host AXI4-Lite Slave CSR Interface (host_clk_i domain)
    input  logic [15:0]  s_axi_awaddr_i,
    input  logic         s_axi_awvalid_i,
    output logic         s_axi_awready_o,
    input  logic [31:0]  s_axi_wdata_i,
    input  logic [3:0]   s_axi_wstrb_i,
    input  logic         s_axi_wvalid_i,
    output logic         s_axi_wready_o,
    output logic [1:0]   s_axi_bresp_o,
    output logic         s_axi_bvalid_o,
    input  logic         s_axi_bready_i,

    input  logic [15:0]  s_axi_araddr_i,
    input  logic         s_axi_arvalid_i,
    output logic         s_axi_arready_o,
    output logic [31:0]  s_axi_rdata_o,
    output logic [1:0]   s_axi_rresp_o,
    output logic         s_axi_rvalid_o,
    input  logic         s_axi_rready_i,

    // Host AXI4-Stream High-Throughput 128-bit Weight DMA Ingress (host_clk_i domain)
    input  logic         s_axis_dma_tvalid_i,
    output logic         s_axis_dma_tready_o,
    input  logic [127:0] s_axis_dma_tdata_i,
    input  logic [2:0]   s_axis_dma_tspace_i,
    input  logic [15:0]  s_axis_dma_taddr_i,

    // Optional MBIST SRAM Physical Fault Injection Hook (for ATE/UVM verification)
    input  logic         mbist_fault_inj_en_i,
    input  logic [1:0]   mbist_fault_bank_i,
    input  logic [MBIST_ADDR_W-1:0] mbist_fault_addr_i,
    input  logic [15:0]  mbist_fault_mask_i,

    // Host Interrupt Output (host_clk_i domain)
    output logic         irq_o
);
    // -------------------------------------------------------------------------
    // CSR Address Map (Single Source of Truth matching sw/taalas_csr_map.json)
    // -------------------------------------------------------------------------
    localparam logic [7:0] CSR_CHIP_ID        = 8'h00;
    localparam logic [7:0] CSR_BUILD_CAPS     = 8'h04;
    localparam logic [7:0] CSR_CTRL           = 8'h08;
    localparam logic [7:0] CSR_STATUS         = 8'h0C;
    localparam logic [7:0] CSR_IRQ_ENABLE     = 8'h10;
    localparam logic [7:0] CSR_IRQ_STATUS     = 8'h14;
    localparam logic [7:0] CSR_CMD_CFG        = 8'h18;
    localparam logic [7:0] CSR_TOKEN_IN       = 8'h1C;
    localparam logic [7:0] CSR_TOKEN_OUT      = 8'h20;
    localparam logic [7:0] CSR_DMA_CFG_CTRL   = 8'h24;
    localparam logic [7:0] CSR_DMA_WDATA0     = 8'h28;
    localparam logic [7:0] CSR_DMA_WDATA1     = 8'h2C;
    localparam logic [7:0] CSR_DMA_WDATA2     = 8'h30;
    localparam logic [7:0] CSR_DMA_WDATA3     = 8'h34;
    localparam logic [7:0] CSR_WEIGHT_CRC32   = 8'h38;
    localparam logic [7:0] CSR_WEIGHT_WORDS   = 8'h3C;
    localparam logic [7:0] CSR_MBIST_CTRL     = 8'h40;
    localparam logic [7:0] CSR_MBIST_STATUS   = 8'h44;
    localparam logic [7:0] CSR_MBIST_FAILDATA = 8'h48;
    localparam logic [7:0] CSR_ECC_CTRL       = 8'h4C;
    localparam logic [7:0] CSR_ECC_COUNTS     = 8'h50;
    localparam logic [7:0] CSR_ECC_FAULT_LOG  = 8'h54;
    localparam logic [7:0] CSR_WDT_LOAD       = 8'h58;
    localparam logic [7:0] CSR_WDT_STATUS     = 8'h5C;
    localparam logic [7:0] CSR_PERF_CYCLES_LO = 8'h60;
    localparam logic [7:0] CSR_PERF_CYCLES_HI = 8'h64;
    localparam logic [7:0] CSR_PERF_TOKENS    = 8'h68;
    localparam logic [7:0] CSR_PERF_LOGITS    = 8'h6C;
    localparam logic [7:0] CSR_SCRATCHPAD     = 8'h70;
    localparam logic [7:0] CSR_LOGIT_DATA     = 8'h74;
    localparam logic [7:0] CSR_LOGIT_META     = 8'h78;
    localparam logic [7:0] CSR_DVFS_CTRL      = 8'h7C;
    localparam logic [7:0] CSR_DVFS_STATUS    = 8'h80;
    localparam logic [7:0] CSR_DVFS_THERMAL   = 8'h84;
    localparam logic [7:0] CSR_SOC_POWER_STAT = 8'h88;

    localparam logic [31:0] BUILD_CAPS_VAL = {
        8'(HEAD_BITS),
        8'(MAC_ROWS),
        OPT_SQRT_RADIX4,
        1'b1,            // [14] DMA_ECC_EN
        1'b1,            // [13] MBIST_EN
        1'b1,            // [12] JTAG_EN
        1'b1,            // [11] CDC_EN
        1'b1,            // [10] WDT_EN
        OPT_KV_ECC,      // [9]  INLINE_KV_ECC_EN
        1'b1,            // [8]  ICG_EN
        1'b1,            // [7]  DVFS_PVT_EN
        7'd0
    };

    // -------------------------------------------------------------------------
    // 1. Reset Synchronizers (Async-Assert, Sync-Deassert + DFT Bypass)
    // -------------------------------------------------------------------------
    logic host_sync_rst_n, host_hard_rst_n;
    logic core_hard_rst_n, core_engine_rst_n;
    logic core_soft_rst_req_core, wdt_reset_pulse_core;

    taalas_reset_sync u_host_rst_sync (
        .clk_i            (host_clk_i),
        .async_rst_n_i    (host_rst_n_i),
        .soft_rst_i       (1'b0),
        .dft_rst_bypass_i (dft_rst_bypass_i),
        .rst_n_o          (host_hard_rst_n),
        .sync_rst_n_o     (host_sync_rst_n)
    );

    taalas_reset_sync u_core_rst_sync (
        .clk_i            (core_clk_i),
        .async_rst_n_i    (core_rst_n_i),
        .soft_rst_i       (core_soft_rst_req_core || wdt_reset_pulse_core),
        .dft_rst_bypass_i (dft_rst_bypass_i),
        .rst_n_o          (core_hard_rst_n),
        .sync_rst_n_o     (core_engine_rst_n)
    );

    // -------------------------------------------------------------------------
    // 2. Host-Domain CSR Registers & Toggle Signals to Core Domain
    // -------------------------------------------------------------------------
    logic [31:0] ctrl_reg_q;       // [0]=core_en, [2]=wdt_en, [3]=ecc_en, [5]=irq_en, [6]=logit_cap_en
    logic [31:0] irq_en_q;
    // Only the seven interrupt sources have storage. Reserved CSR bits read as zero.
    logic [6:0]  irq_stat_q;
    logic [31:0] cmd_cfg_q;
    logic [31:0] dma_cfg_ctrl_q;
    logic [31:0] dma_wdata_q [0:2];
    logic [31:0] mbist_cfg_q;
    logic [31:0] ecc_cfg_q;
    logic [31:0] wdt_load_q;
    logic [31:0] scratchpad_q;
    logic [31:0] dvfs_ctrl_q;      // [0]=dvfs_en, [1]=sample_trig(W1P), [15:4]=dro_cnt, [21:16]=active_tiles, [25:22]=c2c_act
    logic [31:0] perf_cycles_hi_snap_q;

    // Host -> Core CDC toggle triggers (MCP safe multi-bit config capture)
    logic        soft_rst_tog_host_q;
    logic        crc_rst_tog_host_q;
    logic        mbist_tog_host_q;
    logic        ecc_inj_tog_host_q;
    logic [13:0] ecc_inj_cfg_host_q;
    logic        wdt_cfg_tog_host_q;
    logic        dvfs_cfg_tog_host_q;
    logic        dvfs_sample_req_host_q;

    // Core -> Host CDC event toggles (7 IRQ sources: [6]=thermal_warn_or_trip)
    logic [6:0]  irq_evt_tog_core_q;
    (* ASYNC_REG = "TRUE" *) logic [6:0] irq_evt_sync1_q, irq_evt_sync2_q, irq_evt_sync3_q;

    // Core -> Host telemetry snapshots (quasi-static or read after busy/done)
    logic        core_busy_core, core_err_sticky_core;
    logic        mbist_running_core, mbist_done_core, mbist_pass_core, mbist_fail_core;
    logic [31:0] mbist_status_core, mbist_faildata_core;
    logic [31:0] weight_crc32_core, weight_words_core;
    logic [31:0] ecc_counts_core, ecc_fault_log_core;
    logic        ecc_sec_sticky_core, ecc_ded_sticky_core;
    logic        wdt_expired_sticky_core;
    logic [31:0] wdt_status_core;
    logic [63:0] perf_cycles_core;
    logic [31:0] perf_tokens_core, perf_logits_core;
    logic [31:0] dvfs_status_core, dvfs_thermal_core, soc_power_stat_core;
    logic        dvfs_warn_core, dvfs_trip_core;

    (* ASYNC_REG = "TRUE" *) logic [11:0] core_flags_sync1_q, core_flags_sync2_q;
    wire [11:0] core_flags_raw = {
        dvfs_trip_core,
        dvfs_warn_core,
        ecc_ded_sticky_core,
        ecc_sec_sticky_core,
        wdt_expired_sticky_core,
        mbist_pass_core,
        mbist_done_core,
        mbist_running_core,
        core_err_sticky_core,
        core_busy_core,
        mbist_fail_core,
        1'b0
    };

    // -------------------------------------------------------------------------
    // 3. Dual-Clock Asynchronous CDC FIFOs (Host <-> Core)
    // -------------------------------------------------------------------------
    // 3a. Weight DMA CDC FIFO: 147 bits = {space[2:0], addr[15:0], data[127:0]}
    //     Protected with dual (72,64) SECDED ECC across CDC boundary -> 163 bits!
    logic [7:0] dma_ecc_lo_host, dma_ecc_hi_host;
    logic       dma_csr_push;
    logic [127:0] dma_mux_data_host;
    logic [2:0]   dma_mux_space_host;
    logic [15:0]  dma_mux_addr_host;
    logic         dma_fifo_wvalid, dma_fifo_wready, dma_fifo_wfull;
    logic         dma_fifo_rvalid, dma_fifo_rready, dma_fifo_rempty;
    logic [162:0] dma_fifo_wdata, dma_fifo_rdata;
    logic [4:0]   dma_fifo_wlevel, dma_fifo_rlevel;

    taalas_secded72_enc u_dma_ecc_enc_lo (.data_i(dma_mux_data_host[63:0]),   .ecc_o(dma_ecc_lo_host));
    taalas_secded72_enc u_dma_ecc_enc_hi (.data_i(dma_mux_data_host[127:64]), .ecc_o(dma_ecc_hi_host));

    assign dma_fifo_wdata = {dma_ecc_hi_host, dma_ecc_lo_host, dma_mux_space_host, dma_mux_addr_host, dma_mux_data_host};

    taalas_async_cdc_fifo #(.DATA_W(163), .DEPTH_LOG2(4)) u_dma_cdc_fifo (
        .wclk_i(host_clk_i), .wrst_n_i(host_sync_rst_n),
        .wvalid_i(dma_fifo_wvalid), .wready_o(dma_fifo_wready), .wdata_i(dma_fifo_wdata),
        .wfull_o(dma_fifo_wfull), .wlevel_o(dma_fifo_wlevel),
        .rclk_i(core_clk_i), .rrst_n_i(core_hard_rst_n),
        .rvalid_o(dma_fifo_rvalid), .rready_i(dma_fifo_rready), .rdata_o(dma_fifo_rdata),
        .rempty_o(dma_fifo_rempty), .rlevel_o(dma_fifo_rlevel)
    );

    // 3b. Inference Command CDC FIFO: 30 bits = {eos_id[8:0], stop_eos, answer_len[9:0], prompt_len[9:0]}
    logic        cmd_fifo_wvalid, cmd_fifo_wready, cmd_fifo_wfull;
    logic        cmd_fifo_rvalid, cmd_fifo_rready, cmd_fifo_rempty;
    logic [29:0] cmd_fifo_wdata, cmd_fifo_rdata;
    logic [3:0]  cmd_fifo_wlevel, cmd_fifo_rlevel;

    taalas_async_cdc_fifo #(.DATA_W(30), .DEPTH_LOG2(3)) u_cmd_cdc_fifo (
        .wclk_i(host_clk_i), .wrst_n_i(host_sync_rst_n),
        .wvalid_i(cmd_fifo_wvalid), .wready_o(cmd_fifo_wready), .wdata_i(cmd_fifo_wdata),
        .wfull_o(cmd_fifo_wfull), .wlevel_o(cmd_fifo_wlevel),
        .rclk_i(core_clk_i), .rrst_n_i(core_hard_rst_n),
        .rvalid_o(cmd_fifo_rvalid), .rready_i(cmd_fifo_rready), .rdata_o(cmd_fifo_rdata),
        .rempty_o(cmd_fifo_rempty), .rlevel_o(cmd_fifo_rlevel)
    );

    // 3c. Token Ingress CDC FIFO: 20 bits
    logic        tok_in_wvalid, tok_in_wready, tok_in_wfull;
    logic        tok_in_rvalid, tok_in_rready, tok_in_rempty;
    logic [19:0] tok_in_wdata, tok_in_rdata;
    logic [4:0]  tok_in_wlevel, tok_in_rlevel;

    taalas_async_cdc_fifo #(.DATA_W(20), .DEPTH_LOG2(4)) u_tok_in_cdc_fifo (
        .wclk_i(host_clk_i), .wrst_n_i(host_sync_rst_n),
        .wvalid_i(tok_in_wvalid), .wready_o(tok_in_wready), .wdata_i(tok_in_wdata),
        .wfull_o(tok_in_wfull), .wlevel_o(tok_in_wlevel),
        .rclk_i(core_clk_i), .rrst_n_i(core_hard_rst_n),
        .rvalid_o(tok_in_rvalid), .rready_i(tok_in_rready), .rdata_o(tok_in_rdata),
        .rempty_o(tok_in_rempty), .rlevel_o(tok_in_rlevel)
    );

    // 3d. Token Egress CDC FIFO: 20 bits = {last, answer, pos[8:0], token[8:0]}
    logic        tok_out_wvalid, tok_out_wready, tok_out_wfull;
    logic        tok_out_rvalid, tok_out_rready, tok_out_rempty;
    logic [19:0] tok_out_wdata, tok_out_rdata;
    logic [4:0]  tok_out_wlevel, tok_out_rlevel;

    taalas_async_cdc_fifo #(.DATA_W(20), .DEPTH_LOG2(4)) u_tok_out_cdc_fifo (
        .wclk_i(core_clk_i), .wrst_n_i(core_hard_rst_n),
        .wvalid_i(tok_out_wvalid), .wready_o(tok_out_wready), .wdata_i(tok_out_wdata),
        .wfull_o(tok_out_wfull), .wlevel_o(tok_out_wlevel),
        .rclk_i(host_clk_i), .rrst_n_i(host_sync_rst_n),
        .rvalid_o(tok_out_rvalid), .rready_i(tok_out_rready), .rdata_o(tok_out_rdata),
        .rempty_o(tok_out_rempty), .rlevel_o(tok_out_rlevel)
    );

    // 3e. Optional Logit Capture CDC FIFO: 41 bits = {logit_id[8:0], logit[31:0]}
    logic        logit_wvalid, logit_wready, logit_wfull;
    logic        logit_rvalid, logit_rready, logit_rempty;
    logic [40:0] logit_wdata, logit_rdata;
    logic [4:0]  logit_wlevel, logit_rlevel;

    taalas_async_cdc_fifo #(.DATA_W(41), .DEPTH_LOG2(4)) u_logit_cdc_fifo (
        .wclk_i(core_clk_i), .wrst_n_i(core_hard_rst_n),
        .wvalid_i(logit_wvalid), .wready_o(logit_wready), .wdata_i(logit_wdata),
        .wfull_o(logit_wfull), .wlevel_o(logit_wlevel),
        .rclk_i(host_clk_i), .rrst_n_i(host_sync_rst_n),
        .rvalid_o(logit_rvalid), .rready_i(logit_rready), .rdata_o(logit_rdata),
        .rempty_o(logit_rempty), .rlevel_o(logit_rlevel)
    );

    // -------------------------------------------------------------------------
    // 4. Host-Domain AXI4-Lite Slave (ARM IHI 0022E AW/W Decoupled + SLVERR)
    // -------------------------------------------------------------------------
    logic        aw_latched_q, w_latched_q;
    logic [15:0] awaddr_latched_q;
    logic [31:0] wdata_latched_q;
    logic [3:0]  wstrb_latched_q;
    logic        bvalid_q, rvalid_q;
    logic [1:0]  bresp_q, rresp_q;
    logic [31:0] rdata_q;

    wire [15:0] eff_awaddr = aw_latched_q ? awaddr_latched_q : s_axi_awaddr_i;
    wire [31:0] eff_wdata  = w_latched_q  ? wdata_latched_q  : s_axi_wdata_i;
    wire [3:0]  eff_wstrb  = w_latched_q  ? wstrb_latched_q  : s_axi_wstrb_i;
    wire [7:0]  wr_offset  = {eff_awaddr[7:2], 2'b00};
    wire [7:0]  rd_offset  = {s_axi_araddr_i[7:2], 2'b00};

    logic [31:0] wr_mask;
    for (genvar b = 0; b < 4; b++) begin : gen_wmask
        assign wr_mask[b*8 +: 8] = {8{eff_wstrb[b]}};
    end

    wire wr_addr_valid = (eff_awaddr[15:8] == 8'h00) && (wr_offset <= CSR_SOC_POWER_STAT);
    wire rd_addr_valid = (s_axi_araddr_i[15:8] == 8'h00) && (rd_offset <= CSR_SOC_POWER_STAT);

    wire aw_ready_comb = !bvalid_q && !aw_latched_q;
    wire w_ready_comb  = !bvalid_q && !w_latched_q;
    wire wr_both_ready = ((s_axi_awvalid_i && aw_ready_comb) || aw_latched_q) &&
                         ((s_axi_wvalid_i  && w_ready_comb)  || w_latched_q);

    // Block CSR push only when target CDC FIFO is momentarily full or AXIS holds DMA
    wire wr_stall_dma  = (wr_offset == CSR_DMA_WDATA3) && (s_axis_dma_tvalid_i || !dma_fifo_wready);
    wire wr_stall_cmd  = (wr_offset == CSR_CMD_CFG) && eff_wdata[31] && !cmd_fifo_wready;
    wire wr_stall_tok  = (wr_offset == CSR_TOKEN_IN) && !tok_in_wready;
    wire axi_wr_fire   = !bvalid_q && wr_both_ready && !(wr_addr_valid && (wr_stall_dma || wr_stall_cmd || wr_stall_tok));

    assign s_axi_awready_o = aw_ready_comb;
    assign s_axi_wready_o  = w_ready_comb;
    assign s_axi_bvalid_o  = bvalid_q;
    assign s_axi_bresp_o   = bresp_q;

    assign s_axi_arready_o = !rvalid_q;
    wire   axi_rd_fire     = s_axi_arvalid_i && !rvalid_q;
    assign s_axi_rvalid_o  = rvalid_q;
    assign s_axi_rdata_o   = rdata_q;
    assign s_axi_rresp_o   = rresp_q;

    // DMA mux between high-throughput AXI4-Stream and CSR 128-bit window
    assign dma_csr_push       = axi_wr_fire && wr_addr_valid && (wr_offset == CSR_DMA_WDATA3);
    assign s_axis_dma_tready_o = dma_fifo_wready;
    assign dma_fifo_wvalid    = s_axis_dma_tvalid_i || dma_csr_push;
    assign dma_mux_data_host  = s_axis_dma_tvalid_i ? s_axis_dma_tdata_i  :
                                {eff_wdata, dma_wdata_q[2], dma_wdata_q[1], dma_wdata_q[0]};
    assign dma_mux_space_host = s_axis_dma_tvalid_i ? s_axis_dma_tspace_i : dma_cfg_ctrl_q[2:0];
    assign dma_mux_addr_host  = s_axis_dma_tvalid_i ? s_axis_dma_taddr_i  : dma_cfg_ctrl_q[18:3];

    // Command & Token-In CDC pushes
    assign cmd_fifo_wvalid = axi_wr_fire && wr_addr_valid && (wr_offset == CSR_CMD_CFG) && eff_wdata[31];
    assign cmd_fifo_wdata  = eff_wdata[29:0];
    assign tok_in_wvalid   = axi_wr_fire && wr_addr_valid && (wr_offset == CSR_TOKEN_IN);
    assign tok_in_wdata    = eff_wdata[19:0];

    // Token-Out & Logit CDC pop-on-read
    assign tok_out_rready = axi_rd_fire && rd_addr_valid && (rd_offset == CSR_TOKEN_OUT) && tok_out_rvalid;
    assign logit_rready   = axi_rd_fire && rd_addr_valid && (rd_offset == CSR_LOGIT_DATA) && logit_rvalid;

    logic [31:0] host_status_word;
    assign host_status_word = {
        17'd0,
        core_flags_sync2_q[11], // [14] dvfs_thermal_trip
        core_flags_sync2_q[10], // [13] dvfs_thermal_warn
        logit_rempty,           // [12]
        (tok_out_rlevel == 5'd16), // [11] host-domain tok_out_full
        tok_out_rempty,         // [10]
        core_flags_sync2_q[9],  // [9] ecc_ded_sticky
        core_flags_sync2_q[8],  // [8] ecc_sec_sticky
        core_flags_sync2_q[7],  // [7] wdt_expired_sticky
        core_flags_sync2_q[6],  // [6] mbist_pass
        core_flags_sync2_q[5],  // [5] mbist_done
        core_flags_sync2_q[4],  // [4] mbist_running
        dma_fifo_wlevel == 5'd0,// [3] dma_cdc_empty (host view)
        dma_fifo_wfull,         // [2] dma_cdc_full
        core_flags_sync2_q[3],  // [1] core_err_sticky
        core_flags_sync2_q[2]   // [0] core_busy
    };

    wire [6:0] irq_evt_pulses_host = irq_evt_sync3_q ^ irq_evt_sync2_q;
    assign irq_o = ctrl_reg_q[5] && (|(irq_stat_q & irq_en_q[6:0]));

    always_ff @(posedge host_clk_i or negedge host_sync_rst_n) begin
        if (!host_sync_rst_n) begin
            aw_latched_q       <= 1'b0;
            w_latched_q        <= 1'b0;
            awaddr_latched_q   <= 16'd0;
            wdata_latched_q    <= 32'd0;
            wstrb_latched_q    <= 4'd0;
            bvalid_q           <= 1'b0;
            bresp_q            <= 2'b00;
            rvalid_q           <= 1'b0;
            rresp_q            <= 2'b00;
            rdata_q            <= 32'd0;
            ctrl_reg_q         <= 32'h0000_000D; // core_en=1, wdt_en=1, ecc_en=1
            irq_en_q           <= 32'd0;
            irq_stat_q         <= 7'd0;
            cmd_cfg_q          <= 32'd0;
            dma_cfg_ctrl_q     <= 32'h8000_0000; // auto_inc_addr=1
            dma_wdata_q[0]     <= 32'd0;
            dma_wdata_q[1]     <= 32'd0;
            dma_wdata_q[2]     <= 32'd0;
            mbist_cfg_q        <= 32'd0;
            ecc_cfg_q          <= 32'd0;
            wdt_load_q            <= 32'h0004_0000; // 262,144 cycles default
            scratchpad_q          <= 32'd0;
            dvfs_ctrl_q           <= 32'h0001_8000; // dvfs_en=0, dro_cnt=2048 nominal (0x800 << 4)
            perf_cycles_hi_snap_q <= 32'd0;
            soft_rst_tog_host_q   <= 1'b0;
            crc_rst_tog_host_q    <= 1'b0;
            mbist_tog_host_q      <= 1'b0;
            ecc_inj_tog_host_q    <= 1'b0;
            ecc_inj_cfg_host_q    <= 14'd0;
            wdt_cfg_tog_host_q    <= 1'b0;
            dvfs_cfg_tog_host_q   <= 1'b0;
            dvfs_sample_req_host_q <= 1'b0;
            irq_evt_sync1_q       <= 7'd0;
            irq_evt_sync2_q       <= 7'd0;
            irq_evt_sync3_q       <= 7'd0;
            core_flags_sync1_q    <= 12'd0;
            core_flags_sync2_q    <= 12'd0;
        end else begin
            // CDC synchronizers (Core -> Host)
            irq_evt_sync1_q    <= irq_evt_tog_core_q;
            irq_evt_sync2_q    <= irq_evt_sync1_q;
            irq_evt_sync3_q    <= irq_evt_sync2_q;
            core_flags_sync1_q <= core_flags_raw;
            core_flags_sync2_q <= core_flags_sync1_q;

            // Latch incoming core IRQ pulses (W1C clear handled below)
            irq_stat_q <= irq_stat_q | irq_evt_pulses_host;

            // AXI4-Lite write response handshake
            if (bvalid_q && s_axi_bready_i) begin
                bvalid_q <= 1'b0;
            end
            if (!axi_wr_fire) begin
                if (s_axi_awvalid_i && aw_ready_comb) begin
                    aw_latched_q     <= 1'b1;
                    awaddr_latched_q <= s_axi_awaddr_i;
                end
                if (s_axi_wvalid_i && w_ready_comb) begin
                    w_latched_q     <= 1'b1;
                    wdata_latched_q <= s_axi_wdata_i;
                    wstrb_latched_q <= s_axi_wstrb_i;
                end
            end else begin
                aw_latched_q <= 1'b0;
                w_latched_q  <= 1'b0;
                bvalid_q     <= 1'b1;
                bresp_q      <= wr_addr_valid ? 2'b00 : 2'b10; // OKAY or SLVERR

                if (wr_addr_valid) begin
                    case (wr_offset)
                        CSR_CTRL: begin
                            ctrl_reg_q <= (ctrl_reg_q & ~wr_mask) | (eff_wdata & wr_mask & 32'hFFFF_FFED);
                            if (eff_wstrb[0] && eff_wdata[1]) soft_rst_tog_host_q <= ~soft_rst_tog_host_q;
                            if (eff_wstrb[0] && eff_wdata[4]) crc_rst_tog_host_q  <= ~crc_rst_tog_host_q;
                        end
                        CSR_IRQ_ENABLE: irq_en_q <= (irq_en_q & ~wr_mask) | (eff_wdata & wr_mask);
                        CSR_IRQ_STATUS: irq_stat_q <= (irq_stat_q & ~(eff_wdata[6:0] & wr_mask[6:0])) | irq_evt_pulses_host;
                        CSR_CMD_CFG:    cmd_cfg_q <= (cmd_cfg_q & ~wr_mask) | (eff_wdata & wr_mask & 32'h7FFF_FFFF);
                        CSR_DMA_CFG_CTRL: dma_cfg_ctrl_q <= (dma_cfg_ctrl_q & ~wr_mask) | (eff_wdata & wr_mask);
                        CSR_DMA_WDATA0: dma_wdata_q[0] <= (dma_wdata_q[0] & ~wr_mask) | (eff_wdata & wr_mask);
                        CSR_DMA_WDATA1: dma_wdata_q[1] <= (dma_wdata_q[1] & ~wr_mask) | (eff_wdata & wr_mask);
                        CSR_DMA_WDATA2: dma_wdata_q[2] <= (dma_wdata_q[2] & ~wr_mask) | (eff_wdata & wr_mask);
                        CSR_DMA_WDATA3: begin
                            if (dma_cfg_ctrl_q[31]) begin
                                dma_cfg_ctrl_q[18:3] <= dma_cfg_ctrl_q[18:3] + 16'd1;
                            end
                        end
                        CSR_MBIST_CTRL: begin
                            mbist_cfg_q <= (mbist_cfg_q & ~wr_mask) | (eff_wdata & wr_mask & 32'hFFFF_FFFE);
                            if (eff_wstrb[0] && eff_wdata[0]) mbist_tog_host_q <= ~mbist_tog_host_q;
                        end
                        CSR_ECC_CTRL: begin
                            ecc_cfg_q <= (ecc_cfg_q & ~wr_mask) | (eff_wdata & wr_mask);
                            if (eff_wstrb[0] && (eff_wdata[0] || eff_wdata[1])) begin
                                ecc_inj_cfg_host_q <= eff_wdata[13:0];
                                ecc_inj_tog_host_q <= ~ecc_inj_tog_host_q;
                            end
                        end
                        CSR_WDT_LOAD: begin
                            wdt_load_q         <= (wdt_load_q & ~wr_mask) | (eff_wdata & wr_mask);
                            wdt_cfg_tog_host_q <= ~wdt_cfg_tog_host_q;
                        end
                        CSR_SCRATCHPAD: scratchpad_q <= (scratchpad_q & ~wr_mask) | (eff_wdata & wr_mask);
                        CSR_DVFS_CTRL: begin
                            dvfs_ctrl_q            <= (dvfs_ctrl_q & ~wr_mask) | (eff_wdata & wr_mask & 32'hFFFF_FFFD);
                            dvfs_sample_req_host_q <= eff_wstrb[0] && eff_wdata[1];
                            dvfs_cfg_tog_host_q    <= ~dvfs_cfg_tog_host_q;
                        end
                        default: ;
                    endcase
                end
            end

            // AXI4-Lite read channel
            if (rvalid_q && s_axi_rready_i) begin
                rvalid_q <= 1'b0;
            end
            if (axi_rd_fire) begin
                rvalid_q <= 1'b1;
                rresp_q  <= rd_addr_valid ? 2'b00 : 2'b10; // OKAY or SLVERR
                if (!rd_addr_valid) begin
                    rdata_q <= 32'hDEAD_BAD0;
                end else begin
                    case (rd_offset)
                        CSR_CHIP_ID:        rdata_q <= CHIP_ID_VAL;
                        CSR_BUILD_CAPS:     rdata_q <= BUILD_CAPS_VAL;
                        CSR_CTRL:           rdata_q <= ctrl_reg_q;
                        CSR_STATUS:         rdata_q <= host_status_word;
                        CSR_IRQ_ENABLE:     rdata_q <= irq_en_q;
                        CSR_IRQ_STATUS:     rdata_q <= {25'd0, irq_stat_q};
                        CSR_CMD_CFG:        rdata_q <= cmd_cfg_q;
                        CSR_TOKEN_OUT:      rdata_q <= tok_out_rvalid ? {1'b1, 11'd0, tok_out_rdata} : 32'd0;
                        CSR_DMA_CFG_CTRL:   rdata_q <= dma_cfg_ctrl_q;
                        CSR_DMA_WDATA0:     rdata_q <= dma_wdata_q[0];
                        CSR_DMA_WDATA1:     rdata_q <= dma_wdata_q[1];
                        CSR_DMA_WDATA2:     rdata_q <= dma_wdata_q[2];
                        CSR_WEIGHT_CRC32:   rdata_q <= ~weight_crc32_core;
                        CSR_WEIGHT_WORDS:   rdata_q <= weight_words_core;
                        CSR_MBIST_CTRL:     rdata_q <= mbist_cfg_q;
                        CSR_MBIST_STATUS:   rdata_q <= mbist_status_core;
                        CSR_MBIST_FAILDATA: rdata_q <= mbist_faildata_core;
                        CSR_ECC_CTRL:       rdata_q <= ecc_cfg_q;
                        CSR_ECC_COUNTS:     rdata_q <= ecc_counts_core;
                        CSR_ECC_FAULT_LOG:  rdata_q <= ecc_fault_log_core;
                        CSR_WDT_LOAD:       rdata_q <= wdt_load_q;
                        CSR_WDT_STATUS:     rdata_q <= wdt_status_core;
                        CSR_PERF_CYCLES_LO: begin
                            rdata_q               <= perf_cycles_core[31:0];
                            perf_cycles_hi_snap_q <= perf_cycles_core[63:32];
                        end
                        CSR_PERF_CYCLES_HI: rdata_q <= perf_cycles_hi_snap_q;
                        CSR_PERF_TOKENS:    rdata_q <= perf_tokens_core;
                        CSR_PERF_LOGITS:    rdata_q <= perf_logits_core;
                        CSR_SCRATCHPAD:     rdata_q <= scratchpad_q;
                        CSR_LOGIT_DATA:     rdata_q <= logit_rvalid ? logit_rdata[31:0] : 32'd0;
                        CSR_LOGIT_META:     rdata_q <= {logit_rvalid, 22'd0, logit_rdata[40:32]};
                        CSR_DVFS_CTRL:      rdata_q <= dvfs_ctrl_q;
                        CSR_DVFS_STATUS:    rdata_q <= dvfs_status_core;
                        CSR_DVFS_THERMAL:   rdata_q <= dvfs_thermal_core;
                        CSR_SOC_POWER_STAT: rdata_q <= soc_power_stat_core;
                        default:            rdata_q <= 32'd0;
                    endcase
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // 5. Core Clock Domain: CDC Sync, CRC-32, SECDED ECC, Watchdog, Engine, MBIST
    // -------------------------------------------------------------------------
    function automatic logic [31:0] crc32_ieee_128b(
        input logic [31:0]  crc_in,
        input logic [127:0] data_in
    );
        logic [31:0] c;
        c = crc_in;
        for (int bit_i = 0; bit_i < 128; bit_i++) begin
            if ((c[0] ^ data_in[bit_i]) == 1'b1)
                c = {1'b0, c[31:1]} ^ 32'hEDB88320;
            else
                c = {1'b0, c[31:1]};
        end
        crc32_ieee_128b = c;
    endfunction

    // Synchronize Host -> Core toggle triggers and static control bits
    (* ASYNC_REG = "TRUE" *) logic [2:0] soft_rst_sync_q, crc_rst_sync_q, mbist_host_sync_q;
    (* ASYNC_REG = "TRUE" *) logic [2:0] ecc_inj_sync_q, wdt_cfg_sync_q, dvfs_cfg_sync_q;
    (* ASYNC_REG = "TRUE" *) logic [6:0] ctrl_sync1_q, ctrl_sync2_q;

    wire soft_rst_pulse_core   = (soft_rst_sync_q[2]   != soft_rst_sync_q[1]);
    wire crc_rst_pulse_core    = (crc_rst_sync_q[2]    != crc_rst_sync_q[1]);
    wire mbist_host_pulse_core = (mbist_host_sync_q[2] != mbist_host_sync_q[1]);
    wire ecc_inj_pulse_core    = (ecc_inj_sync_q[2]    != ecc_inj_sync_q[1]);
    wire wdt_cfg_pulse_core    = (wdt_cfg_sync_q[2]    != wdt_cfg_sync_q[1]);
    wire dvfs_cfg_pulse_core   = (dvfs_cfg_sync_q[2]   != dvfs_cfg_sync_q[1]);

    assign core_soft_rst_req_core = soft_rst_pulse_core;

    wire core_en_c        = ctrl_sync2_q[0];
    wire wdt_en_c         = ctrl_sync2_q[2];
    wire ecc_en_c         = ctrl_sync2_q[3];
    wire logit_cap_en_c   = ctrl_sync2_q[6];

    // CDC-safe core-domain shadows captured strictly on synchronized toggle pulses
    logic [31:0] wdt_load_core_q;
    logic        mbist_cb_core_q;
    logic [11:0] mbist_max_core_q;
    logic        mbist_host_start_d1_q;
    logic        dvfs_en_core_q;
    logic        dvfs_sample_pulse_q;
    logic [11:0] dvfs_dro_core_q;
    logic [5:0]  dvfs_tiles_core_q;
    logic [3:0]  dvfs_c2c_core_q;

    // -------------------------------------------------------------------------
    // 5a. Closed-Loop PVT Thermal Governor (M19) & Glitch-Free ICG Cell
    // -------------------------------------------------------------------------
    logic [15:0] dvfs_temp_q8_8, dvfs_power_q8_8, dvfs_switch_cnt, dvfs_throttle_cnt;
    logic [11:0] dvfs_vdd_mv;
    logic [1:0]  dvfs_active_pstate, dvfs_target_pstate;
    logic        dvfs_dfs_clk_en, dvfs_pstate_busy;
    logic        dvfs_warn_prev_q, dvfs_trip_prev_q;
    logic [15:0] icg_gated_cnt_q;

    taalas_dvfs_pvt_controller u_dvfs_pvt (
        .clk                      (core_clk_i),
        .rst_n                    (core_hard_rst_n),
        .dvfs_en_i                (dvfs_en_core_q),
        .sample_valid_i           (dvfs_sample_pulse_q),
        .dro_cnt_i                (dvfs_dro_core_q),
        .active_tiles_cnt_i       (dvfs_tiles_core_q),
        .c2c_activity_i           (dvfs_c2c_core_q),
        .kp_q8_8_i                (16'sd0),
        .ki_q8_8_i                (16'sd0),
        .kd_q8_8_i                (16'sd0),
        .temp_c_q8_8_o            (dvfs_temp_q8_8),
        .vdd_mv_o                 (dvfs_vdd_mv),
        .est_power_w_q8_8_o       (dvfs_power_q8_8),
        .pid_err_q8_8_o           (),
        .pid_integ_o              (),
        .pid_out_o                (),
        .target_pstate_o          (dvfs_target_pstate),
        .active_pstate_o          (dvfs_active_pstate),
        .clk_path_en_o            (),
        .dfs_clk_en_o             (dvfs_dfs_clk_en),
        .clk_gate_ack_o           (),
        .pstate_transition_busy_o (dvfs_pstate_busy),
        .thermal_warn_irq_o       (dvfs_warn_core),
        .thermal_trip_irq_o       (dvfs_trip_core),
        .pstate_switch_cnt_o      (dvfs_switch_cnt),
        .throttle_cycles_cnt_o    (dvfs_throttle_cnt)
    );

    assign dvfs_status_core    = {dvfs_switch_cnt[11:0], dvfs_vdd_mv, dvfs_dfs_clk_en,
                                  dvfs_pstate_busy, dvfs_trip_core, dvfs_warn_core,
                                  dvfs_target_pstate, dvfs_active_pstate};
    assign dvfs_thermal_core   = {dvfs_power_q8_8, dvfs_temp_q8_8};
    assign soc_power_stat_core = {dvfs_throttle_cnt, icg_gated_cnt_q};

    // Pending one-shot ECC fault injection latch in core domain
    logic        ecc_inj_pend_sec_q, ecc_inj_pend_ded_q;
    logic [5:0]  ecc_inj_bit0_q, ecc_inj_bit1_q;

    // Decode incoming 163-bit DMA CDC word with dual (72,64) SECDED ECC
    wire [127:0] dma_raw_data  = dma_fifo_rdata[127:0];
    wire [15:0]  dma_raw_addr  = dma_fifo_rdata[143:128];
    wire [2:0]   dma_raw_space = dma_fifo_rdata[146:144];
    wire [7:0]   dma_raw_ecc_lo = dma_fifo_rdata[154:147];
    wire [7:0]   dma_raw_ecc_hi = dma_fifo_rdata[162:155];

    logic [63:0] dma_lo_faulted;
    always_comb begin
        dma_lo_faulted = dma_raw_data[63:0];
        if (dma_fifo_rvalid && (ecc_inj_pend_sec_q || ecc_inj_pend_ded_q)) begin
            dma_lo_faulted[ecc_inj_bit0_q] = ~dma_lo_faulted[ecc_inj_bit0_q];
            if (ecc_inj_pend_ded_q) begin
                dma_lo_faulted[ecc_inj_bit1_q] = ~dma_lo_faulted[ecc_inj_bit1_q];
            end
        end
    end

    logic [63:0] dma_lo_corr, dma_hi_corr;
    logic [7:0]  dma_syn_lo, dma_syn_hi;
    logic        dma_sec_lo, dma_ded_lo, dma_sec_hi, dma_ded_hi;

    taalas_secded72_dec u_dma_ecc_dec_lo (
        .data_i(dma_lo_faulted), .ecc_i(dma_raw_ecc_lo),
        .data_corr_o(dma_lo_corr), .syndrome_o(dma_syn_lo),
        .sec_err_o(dma_sec_lo), .ded_err_o(dma_ded_lo)
    );
    taalas_secded72_dec u_dma_ecc_dec_hi (
        .data_i(dma_raw_data[127:64]), .ecc_i(dma_raw_ecc_hi),
        .data_corr_o(dma_hi_corr), .syndrome_o(dma_syn_hi),
        .sec_err_o(dma_sec_hi), .ded_err_o(dma_ded_hi)
    );

    wire dma_any_sec = ecc_en_c && (dma_sec_lo || dma_sec_hi);
    wire dma_any_ded = ecc_en_c && (dma_ded_lo || dma_ded_hi);
    wire [127:0] dma_clean_data = ecc_en_c ? {dma_hi_corr, dma_lo_corr} : dma_raw_data;

    // Stories260K real-model core signals
    logic        core_cfg_ready, core_cmd_ready, core_in_ready;
    logic        core_logit_valid, core_out_valid;
    logic [8:0]  core_logit_id, core_token_o, core_pos_o;
    logic signed [31:0] core_logit_o;
    logic        core_answer_o, core_last_o, core_error_o, core_busy_o;

    // Glitch-free ICG for compute engine: gates off clock when idle/disabled or
    // during DVFS fractional DFS throttling, with full DFT scan-enable bypass.
    // All ungated<->gated CDC FIFO handshakes are qualified by `core_clk_en`
    // so zero tokens/weights are ever dropped or duplicated across gated cycles.
    wire core_clk_en = ((!core_engine_rst_n) || core_soft_rst_req_core || wdt_reset_pulse_core ||
                        ((core_en_c || core_busy_o) && (!dvfs_en_core_q || dvfs_dfs_clk_en)));
    logic core_engine_clk;

    taalas_icg_cell u_core_engine_icg (
        .clk_i         (core_clk_i),
        .en_i          (core_clk_en),
        .dft_scan_en_i (dft_scan_en_i),
        .gclk_o        (core_engine_clk)
    );

    // Only accept DMA words when core clock is active, enabled, idle/ready, and MBIST not active
    wire dma_fire_core = core_clk_en && dma_fifo_rvalid && core_en_c && !mbist_running_core && core_cfg_ready;
    assign dma_fifo_rready = dma_fire_core;
    // Block corrupted DED word from polluting SRAM weights
    wire core_cfg_valid_drv = dma_fire_core && !dma_any_ded;

    // Preserve strict ordering: CMD executes only after DMA CDC FIFO is drained
    wire cmd_fire_core = core_clk_en && cmd_fifo_rvalid && dma_fifo_rempty && core_en_c && !mbist_running_core && core_cmd_ready;
    assign cmd_fifo_rready = cmd_fire_core;

    wire tok_in_fire_core = core_clk_en && tok_in_rvalid && core_in_ready;
    assign tok_in_rready  = tok_in_fire_core;

    assign tok_out_wvalid = core_clk_en && core_out_valid;
    assign tok_out_wdata  = {core_last_o, core_answer_o, core_pos_o, core_token_o};

    assign logit_wvalid   = core_clk_en && logit_cap_en_c && core_logit_valid;
    assign logit_wdata    = {core_logit_id, core_logit_o};
    wire   core_logit_ready_drv = logit_cap_en_c ? logit_wready : 1'b1;

    taalas_stories260k_top #(
        .MAC_ROWS        (MAC_ROWS),
        .HEAD_BITS       (HEAD_BITS),
        .OPT_SQRT_RADIX4 (OPT_SQRT_RADIX4),
        .OPT_KV_ECC      (OPT_KV_ECC)
    ) u_stories260k_core (
        .clk           (core_engine_clk),
        .rst_n         (core_engine_rst_n),
        .cfg_valid_i   (core_cfg_valid_drv),
        .cfg_ready_o   (core_cfg_ready),
        .cfg_space_i   (dma_raw_space),
        .cfg_addr_i    (dma_raw_addr),
        .cfg_data_i    (dma_clean_data),
        .cmd_valid_i   (cmd_fire_core),
        .cmd_ready_o   (core_cmd_ready),
        .prompt_len_i  (cmd_fifo_rdata[9:0]),
        .answer_len_i  (cmd_fifo_rdata[19:10]),
        .stop_eos_i    (cmd_fifo_rdata[20]),
        .eos_id_i      (cmd_fifo_rdata[29:21]),
        .in_valid_i    (tok_in_rvalid),
        .in_ready_o    (core_in_ready),
        .token_i       (tok_in_rdata),
        .logit_valid_o (core_logit_valid),
        .logit_ready_i (core_logit_ready_drv),
        .logit_id_o    (core_logit_id),
        .logit_o       (core_logit_o),
        .out_valid_o   (core_out_valid),
        .out_ready_i   (tok_out_wready),
        .token_o       (core_token_o),
        .pos_o         (core_pos_o),
        .answer_o      (core_answer_o),
        .last_o        (core_last_o),
        .error_o       (core_error_o),
        .busy_o        (core_busy_o)
    );

    // -------------------------------------------------------------------------
    // 6. Production March C- SRAM MBIST + Real SG13G2 BIST-Capable SRAM Array
    // -------------------------------------------------------------------------
    logic                        jtag_mbist_start, jtag_mbist_cb;
    logic [11:0]                 jtag_mbist_max_addr;
    logic                        mbist_bist_en, mbist_bist_wen, mbist_bist_ren;
    logic [MBIST_NUM_BANKS-1:0]  mbist_bist_men;
    logic [MBIST_ADDR_W-1:0]     mbist_bist_addr;
    logic [15:0]                 mbist_bist_din, mbist_bist_bm;
    logic [MBIST_NUM_BANKS*16-1:0] mbist_sram_dout_flat;
    logic [2:0]                  mbist_fail_stage;
    logic [3:0]                  mbist_fail_bank;
    logic [MBIST_ADDR_W-1:0]     mbist_fail_addr;
    logic [15:0]                 mbist_fail_exp, mbist_fail_obs;
    logic [8:0]                  mbist_fail_cnt;

    wire mbist_any_start      = jtag_mbist_start || mbist_host_start_d1_q;
    wire mbist_sel_cb         = jtag_mbist_start ? jtag_mbist_cb       : mbist_cb_core_q;
    wire [11:0] mbist_sel_max = jtag_mbist_start ? jtag_mbist_max_addr : mbist_max_core_q;

    taalas_sram_mbist_ctrl #(
        .NUM_BANKS (MBIST_NUM_BANKS),
        .ADDR_W    (MBIST_ADDR_W),
        .DATA_W    (16)
    ) u_sram_mbist_ctrl (
        .clk_i            (core_clk_i),
        .rst_n_i          (core_hard_rst_n),
        .start_i          (mbist_any_start),
        .checkerboard_i   (mbist_sel_cb),
        .max_addr_i       (mbist_sel_max[MBIST_ADDR_W-1:0]),
        .bist_en_o        (mbist_bist_en),
        .bist_men_o       (mbist_bist_men),
        .bist_wen_o       (mbist_bist_wen),
        .bist_ren_o       (mbist_bist_ren),
        .bist_addr_o      (mbist_bist_addr),
        .bist_din_o       (mbist_bist_din),
        .bist_bm_o        (mbist_bist_bm),
        .sram_dout_flat_i (mbist_sram_dout_flat),
        .running_o        (mbist_running_core),
        .done_o           (mbist_done_core),
        .pass_o           (mbist_pass_core),
        .fail_o           (mbist_fail_core),
        .fail_stage_o     (mbist_fail_stage),
        .fail_bank_o      (mbist_fail_bank),
        .fail_addr_o      (mbist_fail_addr),
        .fail_exp_o       (mbist_fail_exp),
        .fail_obs_o       (mbist_fail_obs),
        .fail_cnt_o       (mbist_fail_cnt)
    );

    // 4 physical BIST-connected SRAM banks (real IHP SG13G2 macros when TAALAS_STORIES_SG13 is defined)
    for (genvar bk = 0; bk < MBIST_NUM_BANKS; bk++) begin : gen_mbist_sram_bank
        wire [15:0] bank_raw_dout;
        wire [15:0] fault_xor = (mbist_fault_inj_en_i && (mbist_fault_bank_i == 2'(bk)) &&
                                 (mbist_bist_addr == mbist_fault_addr_i)) ? mbist_fault_mask_i : 16'h0000;
`ifdef TAALAS_STORIES_SG13
        RM_IHPSG13_1P_4096x16_c3_bm_bist u_sg13_sram (
            .A_CLK       (core_clk_i),
            .A_MEN       (1'b0),
            .A_WEN       (1'b0),
            .A_REN       (1'b0),
            .A_DLY       (1'b1),
            .A_ADDR      (12'd0),
            .A_DIN       (16'd0),
            .A_BM        (16'hFFFF),
            .A_DOUT      (bank_raw_dout),
            .A_BIST_CLK  (core_clk_i),
            .A_BIST_EN   (mbist_bist_en),
            .A_BIST_MEN  (mbist_bist_men[bk]),
            .A_BIST_WEN  (mbist_bist_wen),
            .A_BIST_REN  (mbist_bist_ren),
            .A_BIST_ADDR (mbist_bist_addr),
            .A_BIST_DIN  (mbist_bist_din),
            .A_BIST_BM   (mbist_bist_bm)
        );
`elsif TAALAS_STORIES_ASAP7
        // The controller writes FFFF or 00FF. Independent enables preserve
        // the upper byte in M6 without a read-modify-write cycle.
        // Each logical 4096x8 byte lane uses two 2048x39 macros.
        for (genvar lane = 0; lane < 2; lane++) begin : byte_lane
            wire lane_write = mbist_bist_wen && (&mbist_bist_bm[lane*8 +: 8]);
            wire lane_enable = mbist_bist_en && mbist_bist_men[bk] &&
                               (mbist_bist_ren || lane_write);
            taalas_stories_sram #(.DEPTH(1 << MBIST_ADDR_W), .WIDTH(8)) storage (
                .clk  (core_clk_i),
                .en   (lane_enable),
                .we   (lane_write),
                .addr (mbist_bist_addr),
                .din  (mbist_bist_din[lane*8 +: 8]),
                .dout (bank_raw_dout[lane*8 +: 8])
            );
        end
`else
        logic [15:0] mem_bank [0:(1<<MBIST_ADDR_W)-1];
        logic [15:0] dout_q;
        always_ff @(posedge core_clk_i) begin
            if (mbist_bist_en && mbist_bist_men[bk]) begin
                if (mbist_bist_wen) begin
                    mem_bank[mbist_bist_addr] <= (mem_bank[mbist_bist_addr] & ~mbist_bist_bm) |
                                                 (mbist_bist_din & mbist_bist_bm);
                end else if (mbist_bist_ren) begin
                    dout_q <= mem_bank[mbist_bist_addr];
                end
            end
        end
        assign bank_raw_dout = dout_q;
`endif
        assign mbist_sram_dout_flat[bk*16 +: 16] = bank_raw_dout ^ fault_xor;
    end

    assign mbist_status_core   = {mbist_done_core, mbist_pass_core, mbist_fail_core, mbist_running_core,
                                  mbist_fail_stage, mbist_fail_bank, mbist_fail_addr[11:0], mbist_fail_cnt[8:0]};
    assign mbist_faildata_core = {mbist_fail_exp, mbist_fail_obs};

    // -------------------------------------------------------------------------
    // 7. Core Telemetry, Watchdog Hang-Recovery, ECC Logging & JTAG TAP Bridge
    // -------------------------------------------------------------------------
    logic [15:0] ecc_sec_cnt_q, ecc_ded_cnt_q;
    logic [31:0] ecc_fault_log_q;
    logic [31:0] wdt_cnt_q;
    logic [15:0] wdt_reset_cnt_q;
    logic        mbist_done_prev_q;
    logic [31:0] jtag_scratch_q;

    wire core_progress = tok_in_fire_core || (core_clk_en && core_out_valid && tok_out_wready) ||
                         (core_clk_en && core_logit_valid && core_logit_ready_drv) || dma_fire_core || cmd_fire_core;
    wire wdt_hit = wdt_en_c && core_busy_o && !core_progress && (wdt_load_core_q != 32'd0) && (wdt_cnt_q >= wdt_load_core_q);

    always_ff @(posedge core_clk_i or negedge core_hard_rst_n) begin
        if (!core_hard_rst_n) begin
            soft_rst_sync_q         <= 3'b000;
            crc_rst_sync_q          <= 3'b000;
            mbist_host_sync_q       <= 3'b000;
            ecc_inj_sync_q          <= 3'b000;
            wdt_cfg_sync_q          <= 3'b000;
            dvfs_cfg_sync_q         <= 3'b000;
            ctrl_sync1_q            <= 7'h0D;
            ctrl_sync2_q            <= 7'h0D;
            wdt_load_core_q         <= 32'h0004_0000;
            mbist_cb_core_q         <= 1'b0;
            mbist_max_core_q        <= 12'd0;
            mbist_host_start_d1_q   <= 1'b0;
            dvfs_en_core_q          <= 1'b0;
            dvfs_sample_pulse_q     <= 1'b0;
            dvfs_dro_core_q         <= 12'd2048;
            dvfs_tiles_core_q       <= 6'd1;
            dvfs_c2c_core_q         <= 4'd0;
            dvfs_warn_prev_q        <= 1'b0;
            dvfs_trip_prev_q        <= 1'b0;
            icg_gated_cnt_q         <= 16'd0;
            weight_crc32_core       <= 32'hFFFF_FFFF;
            weight_words_core       <= 32'd0;
            ecc_inj_pend_sec_q      <= 1'b0;
            ecc_inj_pend_ded_q      <= 1'b0;
            ecc_inj_bit0_q          <= 6'd0;
            ecc_inj_bit1_q          <= 6'd1;
            ecc_sec_cnt_q           <= 16'd0;
            ecc_ded_cnt_q           <= 16'd0;
            ecc_fault_log_q         <= 32'd0;
            ecc_sec_sticky_core     <= 1'b0;
            ecc_ded_sticky_core     <= 1'b0;
            wdt_cnt_q               <= 32'd0;
            wdt_reset_cnt_q         <= 16'd0;
            wdt_reset_pulse_core    <= 1'b0;
            wdt_expired_sticky_core <= 1'b0;
            core_err_sticky_core    <= 1'b0;
            perf_cycles_core        <= 64'd0;
            perf_tokens_core        <= 32'd0;
            perf_logits_core        <= 32'd0;
            irq_evt_tog_core_q      <= 7'd0;
            mbist_done_prev_q       <= 1'b0;
        end else begin
            soft_rst_sync_q       <= {soft_rst_sync_q[1:0], soft_rst_tog_host_q};
            crc_rst_sync_q        <= {crc_rst_sync_q[1:0], crc_rst_tog_host_q};
            mbist_host_sync_q     <= {mbist_host_sync_q[1:0], mbist_tog_host_q};
            ecc_inj_sync_q        <= {ecc_inj_sync_q[1:0], ecc_inj_tog_host_q};
            wdt_cfg_sync_q        <= {wdt_cfg_sync_q[1:0], wdt_cfg_tog_host_q};
            dvfs_cfg_sync_q       <= {dvfs_cfg_sync_q[1:0], dvfs_cfg_tog_host_q};
            ctrl_sync1_q          <= ctrl_reg_q[6:0];
            ctrl_sync2_q          <= ctrl_sync1_q;

            // CDC-safe MCP captures
            if (wdt_cfg_pulse_core) begin
                wdt_load_core_q <= wdt_load_q;
            end
            mbist_host_start_d1_q <= mbist_host_pulse_core;
            if (mbist_host_pulse_core) begin
                mbist_cb_core_q  <= mbist_cfg_q[1];
                mbist_max_core_q <= mbist_cfg_q[15:4];
            end
            dvfs_sample_pulse_q <= 1'b0;
            if (dvfs_cfg_pulse_core) begin
                dvfs_en_core_q      <= dvfs_ctrl_q[0];
                dvfs_dro_core_q     <= dvfs_ctrl_q[15:4];
                dvfs_tiles_core_q   <= dvfs_ctrl_q[21:16];
                dvfs_c2c_core_q     <= dvfs_ctrl_q[25:22];
                dvfs_sample_pulse_q <= dvfs_sample_req_host_q;
            end

            if (!core_clk_en) begin
                icg_gated_cnt_q <= icg_gated_cnt_q + 16'd1;
            end

            perf_cycles_core  <= perf_cycles_core + 64'd1;
            if (core_clk_en && core_out_valid && tok_out_wready) begin
                perf_tokens_core <= perf_tokens_core + 32'd1;
                if (core_last_o) irq_evt_tog_core_q[0] <= ~irq_evt_tog_core_q[0]; // IRQ[0]: inference_done
            end
            if (core_clk_en && core_logit_valid && core_logit_ready_drv) begin
                perf_logits_core <= perf_logits_core + 32'd1;
            end
            if (core_clk_en && core_error_o) begin
                core_err_sticky_core  <= 1'b1;
                irq_evt_tog_core_q[5] <= ~irq_evt_tog_core_q[5]; // IRQ[5]: core_error / KV DED
            end

            // DVFS thermal warning/trip rising edge -> IRQ[6]
            dvfs_warn_prev_q <= dvfs_warn_core;
            dvfs_trip_prev_q <= dvfs_trip_core;
            if ((dvfs_warn_core && !dvfs_warn_prev_q) || (dvfs_trip_core && !dvfs_trip_prev_q)) begin
                irq_evt_tog_core_q[6] <= ~irq_evt_tog_core_q[6];
            end

            // CRC-32 accumulation over accepted clean weight words
            if (crc_rst_pulse_core) begin
                weight_crc32_core <= 32'hFFFF_FFFF;
                weight_words_core <= 32'd0;
            end else if (core_cfg_valid_drv) begin
                weight_crc32_core <= crc32_ieee_128b(weight_crc32_core, dma_clean_data);
                weight_words_core <= weight_words_core + 32'd1;
            end

            // ECC fault injection latch & error logging
            if (ecc_inj_pulse_core) begin
                ecc_inj_pend_sec_q <= ecc_inj_cfg_host_q[0];
                ecc_inj_pend_ded_q <= ecc_inj_cfg_host_q[1];
                ecc_inj_bit0_q     <= ecc_inj_cfg_host_q[7:2];
                ecc_inj_bit1_q     <= ecc_inj_cfg_host_q[13:8];
            end else if (dma_fire_core) begin
                ecc_inj_pend_sec_q <= 1'b0;
                ecc_inj_pend_ded_q <= 1'b0;
            end

            if (dma_fire_core && dma_any_sec) begin
                ecc_sec_cnt_q         <= ecc_sec_cnt_q + 16'd1;
                ecc_sec_sticky_core   <= 1'b1;
                ecc_fault_log_q       <= {dma_sec_lo ? dma_syn_lo : dma_syn_hi, 5'd0, dma_raw_space, dma_raw_addr};
                irq_evt_tog_core_q[1] <= ~irq_evt_tog_core_q[1]; // IRQ[1]: ecc_sec
            end
            if (dma_fire_core && dma_any_ded) begin
                ecc_ded_cnt_q         <= ecc_ded_cnt_q + 16'd1;
                ecc_ded_sticky_core   <= 1'b1;
                ecc_fault_log_q       <= {dma_ded_lo ? dma_syn_lo : dma_syn_hi, 5'd0, dma_raw_space, dma_raw_addr};
                irq_evt_tog_core_q[2] <= ~irq_evt_tog_core_q[2]; // IRQ[2]: ecc_ded
            end

            // Hardware Watchdog hang detection & auto soft-reset recovery
            wdt_reset_pulse_core <= 1'b0;
            if (!wdt_en_c || !core_busy_o || core_progress || wdt_reset_pulse_core) begin
                wdt_cnt_q <= 32'd0;
            end else if (wdt_hit) begin
                wdt_cnt_q               <= 32'd0;
                wdt_reset_pulse_core    <= 1'b1;
                wdt_reset_cnt_q         <= wdt_reset_cnt_q + 16'd1;
                wdt_expired_sticky_core <= 1'b1;
                irq_evt_tog_core_q[3]   <= ~irq_evt_tog_core_q[3]; // IRQ[3]: wdt_timeout
            end else begin
                wdt_cnt_q <= wdt_cnt_q + 32'd1;
            end

            // MBIST completion edge -> IRQ[4]
            mbist_done_prev_q <= mbist_done_core;
            if (mbist_done_core && !mbist_done_prev_q) begin
                irq_evt_tog_core_q[4] <= ~irq_evt_tog_core_q[4];
            end
        end
    end

    assign core_busy_core     = core_busy_o;
    assign ecc_counts_core    = {ecc_ded_cnt_q, ecc_sec_cnt_q};
    assign ecc_fault_log_core = ecc_fault_log_q;
    assign wdt_status_core    = {wdt_reset_cnt_q, wdt_cnt_q[15:0]};

    // IEEE 1149.1 JTAG TAP Controller & Core Debug CSR Bridge
    logic        dbg_csr_req, dbg_csr_we, dbg_csr_ack_q;
    logic [15:0] dbg_csr_addr;
    logic [31:0] dbg_csr_wdata, dbg_csr_rdata_q;

    always_ff @(posedge core_clk_i or negedge core_hard_rst_n) begin
        if (!core_hard_rst_n) begin
            dbg_csr_ack_q   <= 1'b0;
            dbg_csr_rdata_q <= 32'd0;
            jtag_scratch_q  <= 32'h5441_CAFE;
        end else begin
            dbg_csr_ack_q <= 1'b0;
            if (dbg_csr_req && !dbg_csr_ack_q) begin
                dbg_csr_ack_q <= 1'b1;
                if (dbg_csr_we && (dbg_csr_addr[7:0] == CSR_SCRATCHPAD)) begin
                    jtag_scratch_q <= dbg_csr_wdata;
                end
                case (dbg_csr_addr[7:0])
                    CSR_CHIP_ID:        dbg_csr_rdata_q <= CHIP_ID_VAL;
                    CSR_BUILD_CAPS:     dbg_csr_rdata_q <= BUILD_CAPS_VAL;
                    CSR_WEIGHT_CRC32:   dbg_csr_rdata_q <= ~weight_crc32_core;
                    CSR_WEIGHT_WORDS:   dbg_csr_rdata_q <= weight_words_core;
                    CSR_MBIST_STATUS:   dbg_csr_rdata_q <= mbist_status_core;
                    CSR_MBIST_FAILDATA: dbg_csr_rdata_q <= mbist_faildata_core;
                    CSR_ECC_COUNTS:     dbg_csr_rdata_q <= ecc_counts_core;
                    CSR_ECC_FAULT_LOG:  dbg_csr_rdata_q <= ecc_fault_log_core;
                    CSR_WDT_STATUS:     dbg_csr_rdata_q <= wdt_status_core;
                    CSR_PERF_TOKENS:    dbg_csr_rdata_q <= perf_tokens_core;
                    CSR_SCRATCHPAD:     dbg_csr_rdata_q <= jtag_scratch_q;
                    CSR_DVFS_STATUS:    dbg_csr_rdata_q <= dvfs_status_core;
                    CSR_DVFS_THERMAL:   dbg_csr_rdata_q <= dvfs_thermal_core;
                    CSR_SOC_POWER_STAT: dbg_csr_rdata_q <= soc_power_stat_core;
                    default:            dbg_csr_rdata_q <= 32'h0000_0000;
                endcase
            end
        end
    end

    wire [31:0] debug_status_word = {
        wdt_reset_cnt_q[7:0],
        ecc_ded_cnt_q[7:0],
        ecc_sec_cnt_q[7:0],
        mbist_done_core, mbist_pass_core, mbist_fail_core, mbist_running_core,
        wdt_expired_sticky_core, core_err_sticky_core, core_busy_o, core_en_c
    };

    taalas_jtag_tap_ctrl #(
        .IDCODE_VAL (JTAG_IDCODE)
    ) u_jtag_tap (
        .tck_i               (jtag_tck_i),
        .trst_n_i            (jtag_trst_n_i),
        .tms_i               (jtag_tms_i),
        .tdi_i               (jtag_tdi_i),
        .tdo_o               (jtag_tdo_o),
        .tdo_oe_o            (jtag_tdo_oe_o),
        .core_clk_i          (core_clk_i),
        .core_rst_n_i        (core_hard_rst_n),
        .mbist_start_pulse_o (jtag_mbist_start),
        .mbist_cb_o          (jtag_mbist_cb),
        .mbist_max_addr_o    (jtag_mbist_max_addr),
        .mbist_status_i      (mbist_status_core),
        .dbg_csr_req_o       (dbg_csr_req),
        .dbg_csr_we_o        (dbg_csr_we),
        .dbg_csr_addr_o      (dbg_csr_addr),
        .dbg_csr_wdata_o     (dbg_csr_wdata),
        .dbg_csr_ack_i       (dbg_csr_ack_q),
        .dbg_csr_rdata_i     (dbg_csr_rdata_q),
        .debug_status_i      (debug_status_word)
    );

    // -------------------------------------------------------------------------
    // 8. Inline Commercial Protocol & CDC Safety SVA Assertions
    // -------------------------------------------------------------------------
`ifndef SYNTHESIS
    logic bvalid_prev_q, rvalid_prev_q;
    logic [1:0] bresp_prev_q, rresp_prev_q;
    logic [31:0] rdata_prev_q;
    always_ff @(posedge host_clk_i or negedge host_sync_rst_n) begin
        if (!host_sync_rst_n) begin
            bvalid_prev_q <= 1'b0;
            rvalid_prev_q <= 1'b0;
            bresp_prev_q  <= 2'b00;
            rresp_prev_q  <= 2'b00;
            rdata_prev_q  <= 32'd0;
        end else begin
            if (bvalid_prev_q && !s_axi_bready_i) begin
                PROP_SOC_AXI_BVALID_HOLD: assert (bvalid_q && (bresp_q == bresp_prev_q));
            end
            if (rvalid_prev_q && !s_axi_rready_i) begin
                PROP_SOC_AXI_RVALID_HOLD: assert (rvalid_q && (rresp_q == rresp_prev_q) && (rdata_q == rdata_prev_q));
            end
            PROP_SOC_CDC_HOST_BOUNDS: assert (
                (dma_fifo_wlevel <= 5'd16) && (cmd_fifo_wlevel <= 4'd8) &&
                (tok_in_wlevel   <= 5'd16) && (tok_out_rlevel  <= 5'd16) &&
                (logit_rlevel    <= 5'd16)
            );
            bvalid_prev_q <= bvalid_q;
            rvalid_prev_q <= rvalid_q;
            bresp_prev_q  <= bresp_q;
            rresp_prev_q  <= rresp_q;
            rdata_prev_q  <= rdata_q;
        end
    end
`endif
endmodule
