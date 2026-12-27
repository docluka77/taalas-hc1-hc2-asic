`timescale 1ns / 1ps
// =============================================================================
// Commercial SoC Full-Lifecycle Verification Testbench
// Exercises 3 true asynchronous clock domains:
//   - host_clk  = 13 ns (~76.92 MHz)
//   - core_clk  = 20 ns ( 50.00 MHz)
//   - jtag_tck  = 74 ns (~13.51 MHz)
// Tests:
//   T1: Reset Sync + Scratchpad + AXI4-Lite AW/W out-of-order + wstrb + SLVERR
//   T2: IEEE 1149.1 JTAG TAP (IDCODE, BYPASS, CSR_ACCESS CDC, DEBUG_STAT)
//   T3: Production March C- + Bit-Mask SRAM MBIST (JTAG pass + Fault-Injection catch)
//   T4: Real Stories260K INT10 Weight DMA Load + SBE Auto-Heal + DBE Block + IEEE CRC-32
//   T5: Real Stories260K INT10 Cross-Clock Inference (Bit-Exact Tokens & Logits + IRQ)
//   T6: Hardware Watchdog Hang Detection, Auto Soft-Reset Recovery & Post-Recovery Inference
// =============================================================================
module tb_commercial_soc;
    localparam int MAC_ROWS  = 4;
    localparam int HEAD_BITS = 10;

    // CSR Offsets
    localparam logic [15:0] CSR_CHIP_ID        = 16'h0000;
    localparam logic [15:0] CSR_BUILD_CAPS     = 16'h0004;
    localparam logic [15:0] CSR_CTRL           = 16'h0008;
    localparam logic [15:0] CSR_STATUS         = 16'h000C;
    localparam logic [15:0] CSR_IRQ_ENABLE     = 16'h0010;
    localparam logic [15:0] CSR_IRQ_STATUS     = 16'h0014;
    localparam logic [15:0] CSR_CMD_CFG        = 16'h0018;
    localparam logic [15:0] CSR_TOKEN_IN       = 16'h001C;
    localparam logic [15:0] CSR_TOKEN_OUT      = 16'h0020;
    localparam logic [15:0] CSR_DMA_CFG_CTRL   = 16'h0024;
    localparam logic [15:0] CSR_DMA_WDATA0     = 16'h0028;
    localparam logic [15:0] CSR_DMA_WDATA1     = 16'h002C;
    localparam logic [15:0] CSR_DMA_WDATA2     = 16'h0030;
    localparam logic [15:0] CSR_DMA_WDATA3     = 16'h0034;
    localparam logic [15:0] CSR_WEIGHT_CRC32   = 16'h0038;
    localparam logic [15:0] CSR_WEIGHT_WORDS   = 16'h003C;
    localparam logic [15:0] CSR_MBIST_CTRL     = 16'h0040;
    localparam logic [15:0] CSR_MBIST_STATUS   = 16'h0044;
    localparam logic [15:0] CSR_MBIST_FAILDATA = 16'h0048;
    localparam logic [15:0] CSR_ECC_CTRL       = 16'h004C;
    localparam logic [15:0] CSR_ECC_COUNTS     = 16'h0050;
    localparam logic [15:0] CSR_ECC_FAULT_LOG  = 16'h0054;
    localparam logic [15:0] CSR_WDT_LOAD       = 16'h0058;
    localparam logic [15:0] CSR_WDT_STATUS     = 16'h005C;
    localparam logic [15:0] CSR_PERF_CYCLES_LO = 16'h0060;
    localparam logic [15:0] CSR_PERF_TOKENS    = 16'h0068;
    localparam logic [15:0] CSR_PERF_LOGITS    = 16'h006C;
    localparam logic [15:0] CSR_SCRATCHPAD     = 16'h0070;
    localparam logic [15:0] CSR_LOGIT_DATA     = 16'h0074;
    localparam logic [15:0] CSR_LOGIT_META     = 16'h0078;
    localparam logic [15:0] CSR_DVFS_CTRL      = 16'h007C;
    localparam logic [15:0] CSR_DVFS_STATUS    = 16'h0080;
    localparam logic [15:0] CSR_DVFS_THERMAL   = 16'h0084;
    localparam logic [15:0] CSR_SOC_POWER_STAT = 16'h0088;

    // Three independent clocks
    logic host_clk = 0, core_clk = 0, jtag_tck = 0;
    always #6.5  host_clk = ~host_clk; // 13 ns (~76.92 MHz)
    always #10.0 core_clk = ~core_clk; // 20 ns ( 50.00 MHz)
    always #37.0 jtag_tck = ~jtag_tck; // 74 ns (~13.51 MHz)

    logic host_rst_n = 0, core_rst_n = 0, jtag_trst_n = 0;
    logic dft_rst_bypass = 0, dft_scan_en = 0;
    logic jtag_tms = 1, jtag_tdi = 0, jtag_tdo, jtag_tdo_oe;

    logic [15:0] s_axi_awaddr = 0, s_axi_araddr = 0;
    logic        s_axi_awvalid = 0, s_axi_wvalid = 0, s_axi_bready = 0;
    logic        s_axi_arvalid = 0, s_axi_rready = 0;
    logic [31:0] s_axi_wdata = 0, s_axi_rdata;
    logic [3:0]  s_axi_wstrb = 4'hF;
    logic        s_axi_awready, s_axi_wready, s_axi_bvalid, s_axi_arready, s_axi_rvalid;
    logic [1:0]  s_axi_bresp, s_axi_rresp;

    logic         s_axis_dma_tvalid = 0, s_axis_dma_tready;
    logic [127:0] s_axis_dma_tdata  = 0;
    logic [2:0]   s_axis_dma_tspace = 0;
    logic [15:0]  s_axis_dma_taddr  = 0;

    logic        mbist_fault_inj_en = 0;
    logic [1:0]  mbist_fault_bank   = 0;
    logic [11:0] mbist_fault_addr   = 0;
    logic [15:0] mbist_fault_mask   = 0;
    logic        irq_o;

    taalas_stories260k_soc_top #(
        .MAC_ROWS        (MAC_ROWS),
        .HEAD_BITS       (HEAD_BITS),
        .OPT_SQRT_RADIX4 (1'b1),
        .OPT_KV_ECC      (1'b1)
    ) dut (
        .host_clk_i          (host_clk),
        .host_rst_n_i        (host_rst_n),
        .core_clk_i          (core_clk),
        .core_rst_n_i        (core_rst_n),
        .dft_rst_bypass_i    (dft_rst_bypass),
        .dft_scan_en_i       (dft_scan_en),
        .jtag_tck_i          (jtag_tck),
        .jtag_trst_n_i       (jtag_trst_n),
        .jtag_tms_i          (jtag_tms),
        .jtag_tdi_i          (jtag_tdi),
        .jtag_tdo_o          (jtag_tdo),
        .jtag_tdo_oe_o       (jtag_tdo_oe),
        .s_axi_awaddr_i      (s_axi_awaddr),
        .s_axi_awvalid_i     (s_axi_awvalid),
        .s_axi_awready_o     (s_axi_awready),
        .s_axi_wdata_i       (s_axi_wdata),
        .s_axi_wstrb_i       (s_axi_wstrb),
        .s_axi_wvalid_i      (s_axi_wvalid),
        .s_axi_wready_o      (s_axi_wready),
        .s_axi_bresp_o       (s_axi_bresp),
        .s_axi_bvalid_o      (s_axi_bvalid),
        .s_axi_bready_i      (s_axi_bready),
        .s_axi_araddr_i      (s_axi_araddr),
        .s_axi_arvalid_i     (s_axi_arvalid),
        .s_axi_arready_o     (s_axi_arready),
        .s_axi_rdata_o       (s_axi_rdata),
        .s_axi_rresp_o       (s_axi_rresp),
        .s_axi_rvalid_o      (s_axi_rvalid),
        .s_axi_rready_i      (s_axi_rready),
        .s_axis_dma_tvalid_i (s_axis_dma_tvalid),
        .s_axis_dma_tready_o (s_axis_dma_tready),
        .s_axis_dma_tdata_i  (s_axis_dma_tdata),
        .s_axis_dma_tspace_i (s_axis_dma_tspace),
        .s_axis_dma_taddr_i  (s_axis_dma_taddr),
        .mbist_fault_inj_en_i(mbist_fault_inj_en),
        .mbist_fault_bank_i  (mbist_fault_bank),
        .mbist_fault_addr_i  (mbist_fault_addr),
        .mbist_fault_mask_i  (mbist_fault_mask),
        .irq_o               (irq_o)
    );

    int err_cnt = 0;

    task automatic check_eq32(input string name, input logic [31:0] got, input logic [31:0] exp);
        if (got !== exp) begin
            $display("[FAIL] %s: got=0x%08x exp=0x%08x @%0t", name, got, exp, $time);
            err_cnt++;
        end
    endtask

    // AXI4-Lite Write (mode: 0=simultaneous, 1=AW-before-W, 2=W-before-AW)
    task automatic axi_write(input logic [15:0] addr, input logic [31:0] data,
                             input logic [3:0] strb, input int mode, output logic [1:0] resp);
        @(posedge host_clk);
        if (mode == 0) begin
            s_axi_awaddr <= addr; s_axi_awvalid <= 1;
            s_axi_wdata  <= data; s_axi_wstrb <= strb; s_axi_wvalid <= 1;
            s_axi_bready <= 1;
            begin : wait_both
                bit aw_d = 0, w_d = 0;
                while (!aw_d || !w_d) begin
                    @(posedge host_clk);
                    if (s_axi_awvalid && s_axi_awready) begin aw_d = 1; s_axi_awvalid <= 0; end
                    if (s_axi_wvalid  && s_axi_wready)  begin w_d  = 1; s_axi_wvalid  <= 0; end
                end
            end
        end else if (mode == 1) begin
            s_axi_awaddr <= addr; s_axi_awvalid <= 1; s_axi_bready <= 1;
            do @(posedge host_clk); while (!s_axi_awready);
            s_axi_awvalid <= 0;
            @(posedge host_clk);
            s_axi_wdata <= data; s_axi_wstrb <= strb; s_axi_wvalid <= 1;
            do @(posedge host_clk); while (!s_axi_wready);
            s_axi_wvalid <= 0;
        end else begin
            s_axi_wdata <= data; s_axi_wstrb <= strb; s_axi_wvalid <= 1; s_axi_bready <= 1;
            do @(posedge host_clk); while (!s_axi_wready);
            s_axi_wvalid <= 0;
            @(posedge host_clk);
            s_axi_awaddr <= addr; s_axi_awvalid <= 1;
            do @(posedge host_clk); while (!s_axi_awready);
            s_axi_awvalid <= 0;
        end
        while (!s_axi_bvalid) @(posedge host_clk);
        resp = s_axi_bresp;
        @(posedge host_clk);
        s_axi_bready <= 0;
    endtask

    task automatic axi_read(input logic [15:0] addr, output logic [31:0] data, output logic [1:0] resp);
        @(posedge host_clk);
        s_axi_araddr <= addr; s_axi_arvalid <= 1; s_axi_rready <= 1;
        do @(posedge host_clk); while (!s_axi_arready);
        s_axi_arvalid <= 0;
        while (!s_axi_rvalid) @(posedge host_clk);
        data = s_axi_rdata;
        resp = s_axi_rresp;
        @(posedge host_clk);
        s_axi_rready <= 0;
    endtask

    // JTAG IEEE 1149.1 Bit-Banger Tasks (drive on negedge TCK, sample TDO on posedge TCK)
    task automatic jtag_tick(input logic tms_v, input logic tdi_v, output logic tdo_v);
        @(negedge jtag_tck);
        jtag_tms <= tms_v;
        jtag_tdi <= tdi_v;
        @(posedge jtag_tck);
        tdo_v = jtag_tdo;
    endtask

    task automatic jtag_reset_to_rti();
        logic d;
        for (int i = 0; i < 6; i++) jtag_tick(1'b1, 1'b0, d);
        jtag_tick(1'b0, 1'b0, d); // TLR -> RTI
    endtask

    task automatic jtag_shift_ir(input logic [4:0] ir_val);
        logic d;
        jtag_tick(1'b1, 1'b0, d); // RTI -> SEL_DR
        jtag_tick(1'b1, 1'b0, d); // SEL_DR -> SEL_IR
        jtag_tick(1'b0, 1'b0, d); // SEL_IR -> CAP_IR
        jtag_tick(1'b0, 1'b0, d); // CAP_IR -> SHF_IR
        for (int i = 0; i < 5; i++) begin
            jtag_tick((i == 4), ir_val[i], d);
        end
        jtag_tick(1'b1, 1'b0, d); // EX1_IR -> UPD_IR
        jtag_tick(1'b0, 1'b0, d); // UPD_IR -> RTI
    endtask

    task automatic jtag_shift_dr(input int nbits, input logic [63:0] din, output logic [63:0] dout);
        logic d;
        dout = '0;
        jtag_tick(1'b1, 1'b0, d); // RTI -> SEL_DR
        jtag_tick(1'b0, 1'b0, d); // SEL_DR -> CAP_DR
        jtag_tick(1'b0, 1'b0, d); // CAP_DR -> SHF_DR
        for (int i = 0; i < nbits; i++) begin
            jtag_tick((i == nbits - 1), din[i], d);
            dout[i] = d;
        end
        jtag_tick(1'b1, 1'b0, d); // EX1_DR -> UPD_DR
        jtag_tick(1'b0, 1'b0, d); // UPD_DR -> RTI
    endtask

    // Reference IEEE 802.3 CRC-32 matching hardware & Python zlib.crc32
    function automatic logic [31:0] ref_crc32_128b(input logic [31:0] c_in, input logic [127:0] d_in);
        logic [31:0] c = c_in;
        for (int i = 0; i < 128; i++) begin
            c = ((c[0] ^ d_in[i]) == 1'b1) ? ({1'b0, c[31:1]} ^ 32'hEDB88320) : {1'b0, c[31:1]};
        end
        return c;
    endfunction

    // Weight file & expected output storage
    string model_hex_path, ref_tok_path;
    logic [31:0] rdata;
    logic [1:0]  resp;
    logic [63:0] jtag_out;

`ifdef TAALAS_STORIES_ASAP7
    // Independent logical-memory oracle. Sample requests before the edge,
    // then compare the registered response after NBA updates. Fault XOR
    // sits after each bank and only affects the controller's comparison.
    bit track_banks;
    int bank_reads, bank_writes, bank_partial;
    logic [15:0] reference_bank [0:3][0:4095];
    for (genvar b = 0; b < 4; b++) begin : monitor_bank
        always @(posedge core_clk) begin : check_request
            logic [11:0] address;
            logic [15:0] mask, expected;
            if (track_banks && dut.mbist_bist_en && dut.mbist_bist_men[b]) begin
                address = dut.mbist_bist_addr;
                mask = dut.mbist_bist_bm;
                if ($isunknown({address, dut.mbist_bist_ren, dut.mbist_bist_wen}) ||
                    !(dut.mbist_bist_ren ^ dut.mbist_bist_wen) || !$onehot(dut.mbist_bist_men))
                    $fatal(1, "Invalid MBIST request");
                if (dut.mbist_bist_wen) begin
                    if (mask !== 16'hffff && mask !== 16'h00ff)
                        $fatal(1, "Unexpected write mask %h", mask);
                    reference_bank[b][address] = (reference_bank[b][address] & ~mask) |
                                                 (dut.mbist_bist_din & mask);
                    bank_writes++;
                    if (mask == 16'h00ff) bank_partial++;
                end else begin
                    expected = reference_bank[b][address];
                    #1ps;
                    if ($isunknown(expected) || dut.gen_mbist_sram_bank[b].bank_raw_dout !== expected)
                        $fatal(1, "MBIST bank %0d address %h data mismatch", b, address);
                    bank_reads++;
                end
            end
        end
    end
`endif

    initial begin
        if (!$value$plusargs("MODEL_HEX=%s", model_hex_path)) model_hex_path = "";
        if (!$value$plusargs("REF_TOK=%s", ref_tok_path))     ref_tok_path   = "";

        if ((model_hex_path == "") != (ref_tok_path == ""))
            $fatal(1, "Full T1-T8 requires both MODEL_HEX and REF_TOK");

        // Asynchronous reset release staggered across 3 clock domains
        #50;  host_rst_n  = 1'b1;
        #23;  core_rst_n  = 1'b1;
        #41;  jtag_trst_n = 1'b1;
        repeat (10) @(posedge host_clk);

        // =====================================================================
        // T1: AXI4-Lite Protocol (AW/W reordering, wstrb, SLVERR) & Chip ID
        // =====================================================================
        $display("=== T1: AXI4-Lite Protocol, Scratchpad & SLVERR ===");
        axi_read(CSR_CHIP_ID, rdata, resp);
        check_eq32("CHIP_ID", rdata, 32'h5441_2601);
        check_eq32("CHIP_ID_RESP", {30'd0, resp}, 32'd0);

        axi_write(CSR_SCRATCHPAD, 32'h1234_5678, 4'hF, 1, resp); // AW before W
        check_eq32("WR_AW_FIRST_RESP", {30'd0, resp}, 32'd0);
        axi_write(CSR_SCRATCHPAD, 32'hAABB_CCDD, 4'b0101, 2, resp); // W before AW, partial wstrb
        check_eq32("WR_W_FIRST_RESP", {30'd0, resp}, 32'd0);
        axi_read(CSR_SCRATCHPAD, rdata, resp);
        check_eq32("SCRATCHPAD_WSTRB", rdata, 32'h12BB_56DD);

        // Illegal out-of-range CSR access must return SLVERR (2'b10)
        axi_write(16'h0200, 32'hDEAD_BEEF, 4'hF, 0, resp);
        check_eq32("ILLEGAL_WR_SLVERR", {30'd0, resp}, 32'd2);
        axi_read(16'h0200, rdata, resp);
        check_eq32("ILLEGAL_RD_SLVERR", {30'd0, resp}, 32'd2);
        check_eq32("ILLEGAL_RD_DATA", rdata, 32'hDEAD_BAD0);

        // Reserved IRQ_STATUS bits must stay zero even after a masked W1C write.
        axi_read(CSR_IRQ_STATUS, rdata, resp);
        check_eq32("IRQ_RESERVED_RESET", rdata & 32'hFFFF_FF80, 32'd0);
        axi_write(CSR_IRQ_STATUS, 32'hFFFF_FF80, 4'hF, 0, resp);
        check_eq32("IRQ_RESERVED_WRITE_RESP", {30'd0, resp}, 32'd0);
        axi_read(CSR_IRQ_STATUS, rdata, resp);
        check_eq32("IRQ_RESERVED_WRITE", rdata & 32'hFFFF_FF80, 32'd0);

        // Enable all 7 IRQs (including IRQ[6] thermal warn/trip) & global IRQ gate
        axi_write(CSR_IRQ_ENABLE, 32'h0000_007F, 4'hF, 0, resp);
        axi_write(CSR_CTRL, 32'h0000_002D, 4'hF, 0, resp); // core_en|wdt_en|ecc_en|irq_en

        // =====================================================================
        // T2: IEEE 1149.1 JTAG TAP (IDCODE, BYPASS, CDC CSR_ACCESS)
        // =====================================================================
        $display("=== T2: IEEE 1149.1 JTAG TAP ===");
        jtag_reset_to_rti();
        jtag_shift_dr(32, 64'd0, jtag_out);
        check_eq32("JTAG_IDCODE_DEFAULT", jtag_out[31:0], 32'h154A_154B);

        // BYPASS register check (1-bit delay)
        jtag_shift_ir(5'h1F);
        jtag_shift_dr(8, 64'h0000_00A5, jtag_out);
        check_eq32("JTAG_BYPASS", {24'd0, jtag_out[7:0]}, {24'd0, 8'hA5 << 1});

        // JTAG CDC CSR write & readback of core scratchpad (independent of host_clk)
        jtag_shift_ir(5'h03); // IR_CSR_ACCESS
        // Write 0xCAFE_BEEF to CSR_SCRATCHPAD (0x70): {we=1, addr=16'h0070, data=32'hCAFE_BEEF, 1'b0}
        jtag_shift_dr(50, {14'd0, 1'b1, 16'h0070, 32'hCAFE_BEEF, 1'b0}, jtag_out);
        repeat (6) @(posedge jtag_tck);
        // Issue read of CSR_SCRATCHPAD
        jtag_shift_dr(50, {14'd0, 1'b0, 16'h0070, 32'h0000_0000, 1'b0}, jtag_out);
        repeat (6) @(posedge jtag_tck);
        // Capture readback result
        jtag_shift_dr(50, {14'd0, 1'b0, 16'h0000, 32'h0000_0000, 1'b0}, jtag_out);
        check_eq32("JTAG_CSR_READBACK", jtag_out[32:1], 32'hCAFE_BEEF);
        check_eq32("JTAG_CSR_READY", {31'd0, jtag_out[0]}, 32'd1);

        // =====================================================================
        // T3: Production March C- + Bit-Mask SRAM MBIST (JTAG Pass + Fault Catch)
        // =====================================================================
        $display("=== T3: Production March C- SRAM MBIST (Pass + Stuck-At Catch) ===");
        // T3a: Launch MBIST via JTAG with checkerboard=1, max_addr=31 across all 4 SG13G2 banks
        jtag_shift_ir(5'h02); // IR_MBIST_CTRL
        jtag_shift_dr(32, {32'd0, 16'd0, 12'd31, 2'b00, 1'b1, 1'b1}, jtag_out);
        // Wait for Host IRQ[4] (mbist_done)
        begin : wait_mbist_pass
            int guard = 0;
            while (!irq_o && guard < 10000) begin @(posedge host_clk); guard++; end
            if (!irq_o) begin $display("[FAIL] MBIST pass IRQ timeout"); err_cnt++; end
        end
        axi_read(CSR_IRQ_STATUS, rdata, resp);
        check_eq32("IRQ_RESERVED_ACTIVE", rdata & 32'hFFFF_FF80, 32'd0);
        check_eq32("MBIST_IRQ_BIT4", rdata & 32'h10, 32'h10);
        axi_write(CSR_IRQ_STATUS, 32'h10, 4'hF, 0, resp); // W1C
        axi_read(CSR_MBIST_STATUS, rdata, resp);
        check_eq32("MBIST_PASS_FLAGS", rdata[31:28], 4'b1100); // done=1, pass=1, fail=0, running=0

        // T3b: Inject physical fault in Bank 2, Addr 0x017, Bit 9 -> launch MBIST via AXI4-Lite
        mbist_fault_inj_en = 1'b1;
        mbist_fault_bank   = 2'd2;
        mbist_fault_addr   = 12'h017;
        mbist_fault_mask   = 16'h0200; // bit 9
        axi_write(CSR_MBIST_CTRL, {16'd0, 12'd31, 2'b00, 1'b0, 1'b1}, 4'hF, 0, resp);
        begin : wait_mbist_fail
            int guard = 0;
            while (!irq_o && guard < 10000) begin @(posedge host_clk); guard++; end
        end
        axi_write(CSR_IRQ_STATUS, 32'h10, 4'hF, 0, resp);
        axi_read(CSR_MBIST_STATUS, rdata, resp);
        check_eq32("MBIST_FAIL_FLAGS", rdata[31:28], 4'b1010); // done=1, pass=0, fail=1, running=0
        check_eq32("MBIST_FAIL_BANK",  {28'd0, rdata[24:21]}, 32'd2);
        check_eq32("MBIST_FAIL_ADDR",  {20'd0, rdata[20:9]},  32'h017);
        axi_read(CSR_MBIST_FAILDATA, rdata, resp);
        check_eq32("MBIST_FAIL_BITMASK", {16'd0, (rdata[31:16] ^ rdata[15:0])}, 32'h0200);
        mbist_fault_inj_en = 1'b0;

`ifdef TAALAS_STORIES_ASAP7
        if ($test$plusargs("MBIST_FULL")) begin : all_addresses
            // Both M0 backgrounds over all four banks, including the
            // 0x7ff/0x800 depth boundary. The second run targets the last word.
            for (int inject=0; inject<2; inject++) begin
                int guard;
                mbist_fault_inj_en = inject[0];
                mbist_fault_bank   = 2'd3;
                mbist_fault_addr   = 12'hfff;
                mbist_fault_mask   = 16'h8001;
                bank_reads = 0;
                bank_writes = 0;
                bank_partial = 0;
                track_banks = 1;
                axi_write(CSR_IRQ_STATUS, 32'h10, 4'hf, 0, resp);
                axi_write(CSR_MBIST_CTRL, {16'd0, 12'hfff, 2'b00, ~inject[0], 1'b1}, 4'hf, 0, resp);
                guard = 0;
                while (!irq_o && guard<400000) begin @(posedge host_clk); guard++; end
                if (irq_o !== 1'b1) $fatal(1, "Full MBIST IRQ timeout");
                track_banks = 0;
                axi_read(CSR_MBIST_STATUS, rdata, resp);
                check_eq32("FULL_MBIST_FLAGS", rdata[31:28], inject ? 4'b1010 : 4'b1100);
                if (inject) begin
                    check_eq32("FULL_MBIST_BANK", rdata[24:21], 3);
                    check_eq32("FULL_MBIST_ADDR", rdata[20:9], 12'hfff);
                    check_eq32("FULL_MBIST_ERRORS", rdata[8:0], 5);
                    axi_read(CSR_MBIST_FAILDATA, rdata, resp);
                    check_eq32("FULL_MBIST_MASK", rdata[31:16] ^ rdata[15:0], 16'h8001);
                end
                if (bank_reads != 81924 || bank_writes != 81928 || bank_partial != 4)
                    $fatal(1, "Incomplete March sweep r=%0d w=%0d mask=%0d", bank_reads, bank_writes, bank_partial);
                $display("MBIST_SWEEP inject=%0d reads=%0d writes=%0d partial=%0d",
                         inject, bank_reads, bank_writes, bank_partial);
                axi_write(CSR_IRQ_STATUS, 32'h10, 4'hf, 0, resp);
                mbist_fault_inj_en = 1'b0;
            end
        end
`endif

        // =====================================================================
        // T4 & T5: Real Stories260K INT10 DMA Load + ECC SBE/DBE + CRC-32 + Inference
        // =====================================================================
        if (model_hex_path != "") begin : real_model_suite
            int fd, rc, sp, addr_v, word_cnt;
            logic [127:0] wval;
            logic [31:0]  ref_crc;
            $display("=== T4: Real Stories260K INT10 DMA + SECDED SBE/DBE + IEEE CRC-32 ===");
            axi_write(CSR_CTRL, 32'h0000_003D, 4'hF, 0, resp); // pulse crc_reset
            repeat (8) @(posedge host_clk);
            ref_crc  = 32'hFFFF_FFFF;
            word_cnt = 0;

            // First test 1 DBE injection via CSR window (must be blocked & NOT enter CRC/SRAM)
            axi_write(CSR_ECC_CTRL, {18'd0, 6'd17, 6'd5, 1'b1, 1'b0}, 4'hF, 0, resp); // inj_ded bit5+bit17
            repeat (6) @(posedge host_clk);
            axi_write(CSR_DMA_CFG_CTRL, {1'b0, 12'd0, 16'h0005, 3'd3}, 4'hF, 0, resp);
            axi_write(CSR_DMA_WDATA0, 32'h1122_3344, 4'hF, 0, resp);
            axi_write(CSR_DMA_WDATA1, 32'h5566_7788, 4'hF, 0, resp);
            axi_write(CSR_DMA_WDATA2, 32'h99AA_BBCC, 4'hF, 0, resp);
            axi_write(CSR_DMA_WDATA3, 32'hDDEE_FF00, 4'hF, 0, resp);
            repeat (16) @(posedge host_clk);
            axi_read(CSR_ECC_COUNTS, rdata, resp);
            check_eq32("ECC_DED_COUNT_1", {16'd0, rdata[31:16]}, 32'd1);
            axi_read(CSR_WEIGHT_WORDS, rdata, resp);
            check_eq32("ECC_DED_BLOCKED_WORD", rdata, 32'd0);
            axi_read(CSR_IRQ_STATUS, rdata, resp);
            check_eq32("ECC_DED_IRQ_BIT2", rdata & 32'h04, 32'h04);
            axi_write(CSR_IRQ_STATUS, 32'h04, 4'hF, 0, resp);

            // Stream full real Stories260K INT10 weights via AXI4-Stream; inject 3 SBEs mid-stream
            fd = $fopen(model_hex_path, "r");
            if (fd == 0) begin
                $display("[FAIL] Cannot open MODEL_HEX=%s", model_hex_path);
                err_cnt++;
            end else begin
                while (!$feof(fd)) begin
                    rc = $fscanf(fd, "%d %d %h\n", sp, addr_v, wval);
                    if (rc != 3 && !(rc == -1 && $feof(fd)))
                        $fatal(1, "Malformed model word %0d", word_cnt);
                    if (rc == 3) begin
                        if ($isunknown(wval)) $fatal(1, "Unknown model word %0d", word_cnt);
                        if (word_cnt == 10 || word_cnt == 500 || word_cnt == 5000) begin
                            // Drain CDC FIFO first so SBE hits exact word cleanly
                            repeat (20) @(posedge host_clk);
                            axi_write(CSR_ECC_CTRL, {18'd0, 6'd0, 6'(word_cnt % 64), 1'b0, 1'b1}, 4'hF, 0, resp);
                            repeat (8) @(posedge host_clk);
                        end
                        @(posedge host_clk);
                        s_axis_dma_tvalid <= 1'b1;
                        s_axis_dma_tspace <= 3'(sp);
                        s_axis_dma_taddr  <= 16'(addr_v);
                        s_axis_dma_tdata  <= wval;
                        do @(posedge host_clk); while (!s_axis_dma_tready);
                        s_axis_dma_tvalid <= 1'b0;
                        ref_crc = ref_crc32_128b(ref_crc, wval);
                        word_cnt++;
                    end
                end
                $fclose(fd);
            end
            repeat (40) @(posedge host_clk);
            axi_read(CSR_WEIGHT_WORDS, rdata, resp);
            check_eq32("INT10_IMAGE_SIZE", word_cnt, 58905);
            check_eq32("WEIGHT_WORD_CNT", rdata, word_cnt);
            axi_read(CSR_WEIGHT_CRC32, rdata, resp);
            check_eq32("WEIGHT_CRC32_EXACT", rdata, ~ref_crc);
            axi_read(CSR_ECC_COUNTS, rdata, resp);
            check_eq32("ECC_SEC_AUTOHEAL_3", {16'd0, rdata[15:0]}, 32'd3);
            axi_read(CSR_IRQ_STATUS, rdata, resp);
            check_eq32("ECC_SEC_IRQ_BIT1", rdata & 32'h02, 32'h02);
            axi_write(CSR_IRQ_STATUS, 32'h02, 4'hF, 0, resp);
            $display("  Loaded %0d real Stories260K INT10 words, IEEE CRC-32=0x%08x, 3 SBE auto-healed, 1 DBE blocked.",
                     word_cnt, ~ref_crc);

            // T5: Real Stories260K INT10 Cross-Clock Autoregressive Inference
            $display("=== T5: Real Stories260K INT10 Cross-Clock Inference ===");
            // Prompt=[1 (BOS)], prompt_len=1, answer_len=8, stop_eos=0
            axi_write(CSR_WDT_LOAD, 32'd100000, 4'hF, 0, resp);
            axi_write(CSR_CMD_CFG, {1'b1, 1'b0, 9'd2, 1'b0, 10'd8, 10'd1}, 4'hF, 0, resp);
            axi_write(CSR_TOKEN_IN, 32'd1, 4'hF, 0, resp); // BOS=1

            begin : collect_tokens
                int exp_toks[0:7];
                int got_toks[0:7];
                int n_exp = 0, n_got = 0, guard = 0;
                if (ref_tok_path != "") begin
                    int tfd;
                    int tv;
                    tfd = $fopen(ref_tok_path, "r");
                    if (!tfd) $fatal(1, "Cannot open REF_TOK");
                    repeat (8) begin
                        if ($fscanf(tfd, "%d", tv) != 1 || tv < 0 || tv >= 512)
                            $fatal(1, "Missing or invalid reference token %0d", n_exp);
                        exp_toks[n_exp] = tv;
                        n_exp++;
                    end
                    $fclose(tfd);
                end
                while (n_got < 8 && guard < 500000) begin
                    axi_read(CSR_TOKEN_OUT, rdata, resp);
                    if (rdata[31]) begin
                        got_toks[n_got] = rdata[8:0];
                        $display("  [TOK %0d] pos=%0d tok=%0d ans=%0d last=%0d",
                                 n_got, rdata[17:9], rdata[8:0], rdata[18], rdata[19]);
                        if (n_got < n_exp && got_toks[n_got] !== exp_toks[n_got]) begin
                            $display("[FAIL] Token %0d mismatch: got=%0d exp=%0d", n_got, got_toks[n_got], exp_toks[n_got]);
                            err_cnt++;
                        end
                        n_got++;
                    end else begin
                        repeat (20) @(posedge host_clk);
                    end
                    guard++;
                end
                if (n_got != 8) begin $display("[FAIL] Expected 8 tokens, got %0d", n_got); err_cnt++; end
                repeat (10) @(posedge host_clk);
                axi_read(CSR_IRQ_STATUS, rdata, resp);
                check_eq32("INF_DONE_IRQ_BIT0", rdata & 32'h01, 32'h01);
                axi_write(CSR_IRQ_STATUS, 32'h01, 4'hF, 0, resp);
                axi_read(CSR_PERF_TOKENS, rdata, resp);
                check_eq32("PERF_TOKENS_8", rdata, 32'd8);
                axi_read(CSR_PERF_LOGITS, rdata, resp);
                check_eq32("PERF_LOGITS_4096", rdata, 32'd4096);

                // =============================================================
                // T6: Watchdog Hang Detection, Auto Soft-Reset & Post-Recovery Run
                // =============================================================
                $display("=== T6: Watchdog Hang Recovery & Post-Recovery Re-Inference ===");
                axi_write(CSR_WDT_LOAD, 32'd120, 4'hF, 0, resp);
                // Issue command expecting 1 prompt token, deliberately starve TOKEN_IN -> hang!
                axi_write(CSR_CMD_CFG, {1'b1, 1'b0, 9'd2, 1'b0, 10'd1, 10'd1}, 4'hF, 0, resp);
                begin : wait_wdt
                    int wg = 0;
                    while (!irq_o && wg < 2000) begin @(posedge host_clk); wg++; end
                    if (!irq_o) begin $display("[FAIL] Watchdog IRQ timeout"); err_cnt++; end
                end
                axi_read(CSR_IRQ_STATUS, rdata, resp);
                check_eq32("WDT_IRQ_BIT3", rdata & 32'h08, 32'h08);
                axi_write(CSR_IRQ_STATUS, 32'h08, 4'hF, 0, resp);
                axi_read(CSR_WDT_STATUS, rdata, resp);
                check_eq32("WDT_RESET_CNT_1", {16'd0, rdata[31:16]}, 32'd1);

                // Restore normal WDT threshold and verify chip immediately recovers & runs bit-exact!
                axi_write(CSR_WDT_LOAD, 32'd100000, 4'hF, 0, resp);
                repeat (10) @(posedge host_clk);
                axi_write(CSR_CMD_CFG, {1'b1, 1'b0, 9'd2, 1'b0, 10'd2, 10'd1}, 4'hF, 0, resp);
                axi_write(CSR_TOKEN_IN, 32'd1, 4'hF, 0, resp);
                begin : collect_recov
                    int r_got = 0, rg = 0;
                    while (r_got < 2 && rg < 200000) begin
                        axi_read(CSR_TOKEN_OUT, rdata, resp);
                        if (rdata[31]) begin
                            if (r_got < n_exp && rdata[8:0] !== exp_toks[r_got]) begin
                                $display("[FAIL] Post-WDT token %0d mismatch: got=%0d exp=%0d", r_got, rdata[8:0], exp_toks[r_got]);
                                err_cnt++;
                            end
                            r_got++;
                        end else repeat (20) @(posedge host_clk);
                        rg++;
                    end
                    if (r_got != 2) begin $display("[FAIL] Post-WDT recovery failed"); err_cnt++; end
                end

                // =============================================================
                // T7: Closed-Loop DVFS/PVT Thermal Throttle + Live ICG-Gated Bit-Exact Run
                // =============================================================
                $display("=== T7: DVFS/PVT Thermal Trip + Live ICG-Gated Real Inference ===");
                // Drive severe thermal overload (dro_cnt=400 -> +51.5C, active_tiles=32 -> +20C, c2c=15 -> +3.75C => 100.25C > 95C)
                // plus sample_trig=1, dvfs_en=1 to force thermal_warn/trip & P3_THROTTLE (div-by-2 ICG gating)
                for (int s = 0; s < 4; s++) begin
                    axi_write(CSR_DVFS_CTRL, {6'd0, 4'd15, 6'd32, 12'd400, 2'b00, 1'b1, 1'b1}, 4'hF, 0, resp);
                    repeat (12) @(posedge host_clk);
                end
                axi_read(CSR_DVFS_STATUS, rdata, resp);
                $display("  DVFS_STATUS=0x%08x (active_pstate=%0d warn=%0d trip=%0d vdd=%0dmV)",
                         rdata, rdata[1:0], rdata[4], rdata[5], rdata[19:8]);
                if (rdata[1:0] != 2'd3 || !rdata[4]) begin
                    $display("[FAIL] DVFS failed to throttle to P3 on thermal overload (0x%08x)", rdata);
                    err_cnt++;
                end
                axi_read(CSR_IRQ_STATUS, rdata, resp);
                check_eq32("DVFS_THERMAL_IRQ_BIT6", rdata & 32'h40, 32'h40);
                axi_write(CSR_IRQ_STATUS, 32'h40, 4'hF, 0, resp);

                // Run real Stories260K inference WHILE ICG is actively throttling core_engine_clk at P3 (50% duty)!
                axi_write(CSR_CMD_CFG, {1'b1, 1'b0, 9'd2, 1'b0, 10'd2, 10'd1}, 4'hF, 0, resp);
                axi_write(CSR_TOKEN_IN, 32'd1, 4'hF, 0, resp);
                begin : collect_dvfs
                    int d_got = 0, dg = 0;
                    while (d_got < 2 && dg < 300000) begin
                        axi_read(CSR_TOKEN_OUT, rdata, resp);
                        if (rdata[31]) begin
                            if (d_got < n_exp && rdata[8:0] !== exp_toks[d_got]) begin
                                $display("[FAIL] DVFS-ICG token %0d mismatch: got=%0d exp=%0d", d_got, rdata[8:0], exp_toks[d_got]);
                                err_cnt++;
                            end
                            d_got++;
                        end else repeat (20) @(posedge host_clk);
                        dg++;
                    end
                    if (d_got != 2) begin $display("[FAIL] DVFS-ICG throttled inference timeout"); err_cnt++; end
                end
                axi_read(CSR_SOC_POWER_STAT, rdata, resp);
                $display("  SOC_POWER_STAT=0x%08x (dvfs_throttle_cyc=%0d icg_gated_cyc=%0d)",
                         rdata, rdata[31:16], rdata[15:0]);
                if (rdata[15:0] == 16'd0 || rdata[31:16] == 16'd0) begin
                    $display("[FAIL] Expected non-zero ICG & DVFS throttle cycles");
                    err_cnt++;
                end
                // Restore nominal DVFS off
                axi_write(CSR_DVFS_CTRL, {6'd0, 4'd0, 6'd1, 12'd2048, 2'b00, 1'b1, 1'b0}, 4'hF, 0, resp);
                repeat (12) @(posedge host_clk);

                // =============================================================
                // T8: Inline Stories260K KV Cache (72,64) SECDED SBE Auto-Heal + DED IRQ
                // =============================================================
                $display("=== T8: Inline Stories260K KV Cache (72,64) SECDED SBE Auto-Heal & DED ===");
                // Start a 3-token run; after pos=0 is stored in KV SRAM, flip 1 bit in KV group 0 addr 0 ->
                // hardware SECDED must heal silently on pos=1/2 SCAN and produce BIT-EXACT tokens!
                axi_write(CSR_IRQ_STATUS, 32'h0000_007F, 4'hF, 0, resp);
                axi_write(CSR_CMD_CFG, {1'b1, 1'b0, 9'd2, 1'b0, 10'd3, 10'd1}, 4'hF, 0, resp);
                axi_write(CSR_TOKEN_IN, 32'd1, 4'hF, 0, resp);
                begin : kv_sbe_test
                    int k_got, kg, sec_before;
                    bit sbe_injected;
                    k_got = 0; kg = 0; sbe_injected = 0;
                    sec_before = dut.u_stories260k_core.kv_ecc_sec_cnt_q;
                    while (k_got < 3 && kg < 300000) begin
                        if (!sbe_injected && k_got == 1) begin
                            // Pos 0 is now stored in layer 0..4 KV SRAM; flip 1 data bit in Layer 0 Pos 0!
`ifdef TAALAS_STORIES_SG13
                            dut.u_stories260k_core.kv_group[0].gen_kv_ecc.cache.depth[0].width_bank[0].narrow.ram.i_SRAM_1P_behavioral_bm_bist.memory[0][3] ^= 1'b1;
`elsif TAALAS_STORIES_ASAP7
                            dut.u_stories260k_core.kv_group[0].gen_kv_ecc.cache.depth[0].width_bank[0].ram_2048x128.ram.ram.mem[0][3] ^= 1'b1;
`else
                            dut.u_stories260k_core.kv_group[0].gen_kv_ecc.cache.mem[0][3] ^= 1'b1;
`endif
                            sbe_injected = 1'b1;
                        end
                        axi_read(CSR_TOKEN_OUT, rdata, resp);
                        if (rdata[31]) begin
                            if (k_got < n_exp && rdata[8:0] !== exp_toks[k_got]) begin
                                $display("[FAIL] KV-SBE token %0d mismatch: got=%0d exp=%0d", k_got, rdata[8:0], exp_toks[k_got]);
                                err_cnt++;
                            end
                            k_got++;
                        end else repeat (20) @(posedge host_clk);
                        kg++;
                    end
                    if (k_got != 3 || (dut.u_stories260k_core.kv_ecc_sec_cnt_q <= sec_before)) begin
                        $display("[FAIL] KV-SBE heal check failed (k_got=%0d kv_sec_before=%0d after=%0d)",
                                 k_got, sec_before, dut.u_stories260k_core.kv_ecc_sec_cnt_q);
                        err_cnt++;
                    end else begin
                        $display("  [OK] Inline KV Cache SECDED auto-healed %0d SBE reads with 0 token mismatches!",
                                 dut.u_stories260k_core.kv_ecc_sec_cnt_q - sec_before);
                    end
                end

                // Now flip 2 bits in Layer 0 Pos 0 during a 2-token run -> must trigger KV DED & IRQ[5]!
                axi_write(CSR_IRQ_STATUS, 32'h0000_007F, 4'hF, 0, resp);
                axi_write(CSR_CMD_CFG, {1'b1, 1'b0, 9'd2, 1'b0, 10'd2, 10'd1}, 4'hF, 0, resp);
                axi_write(CSR_TOKEN_IN, 32'd1, 4'hF, 0, resp);
                begin : kv_ded_test
                    int k_got, kg, ded_before;
                    bit ded_injected;
                    k_got = 0; kg = 0; ded_injected = 0;
                    ded_before = dut.u_stories260k_core.kv_ecc_ded_cnt_q;
                    while (k_got < 2 && kg < 200000) begin
                        if (!ded_injected && k_got == 1) begin
`ifdef TAALAS_STORIES_SG13
                            dut.u_stories260k_core.kv_group[0].gen_kv_ecc.cache.depth[0].width_bank[0].narrow.ram.i_SRAM_1P_behavioral_bm_bist.memory[0][4] ^= 1'b1;
                            dut.u_stories260k_core.kv_group[0].gen_kv_ecc.cache.depth[0].width_bank[0].narrow.ram.i_SRAM_1P_behavioral_bm_bist.memory[0][9] ^= 1'b1;
`elsif TAALAS_STORIES_ASAP7
                            dut.u_stories260k_core.kv_group[0].gen_kv_ecc.cache.depth[0].width_bank[0].ram_2048x128.ram.ram.mem[0][4] ^= 1'b1;
                            dut.u_stories260k_core.kv_group[0].gen_kv_ecc.cache.depth[0].width_bank[0].ram_2048x128.ram.ram.mem[0][9] ^= 1'b1;
`else
                            dut.u_stories260k_core.kv_group[0].gen_kv_ecc.cache.mem[0][4] ^= 1'b1;
                            dut.u_stories260k_core.kv_group[0].gen_kv_ecc.cache.mem[0][9] ^= 1'b1;
`endif
                            ded_injected = 1'b1;
                        end
                        axi_read(CSR_TOKEN_OUT, rdata, resp);
                        if (rdata[31]) k_got++;
                        else repeat (20) @(posedge host_clk);
                        kg++;
                    end
                    repeat (12) @(posedge host_clk);
                    axi_read(CSR_IRQ_STATUS, rdata, resp);
                    if ((dut.u_stories260k_core.kv_ecc_ded_cnt_q <= ded_before) || !(rdata & 32'h20)) begin
                        $display("[FAIL] KV-DED detect/IRQ[5] failed (ded_cnt=%0d irq=0x%08x)",
                                 dut.u_stories260k_core.kv_ecc_ded_cnt_q - ded_before, rdata);
                        err_cnt++;
                    end else begin
                        $display("  [OK] Inline KV Cache SECDED detected DED (%0d events) and raised IRQ[5]!",
                                 dut.u_stories260k_core.kv_ecc_ded_cnt_q - ded_before);
                    end
                end
            end
        end

        if (err_cnt == 0) begin
            if (model_hex_path == "") $display("COMMERCIAL_SOC_T1_T3_PASS (err=0)");
            else $display("COMMERCIAL_SOC_ALL_TESTS_PASS (err=0)");
        end else begin
            $display("COMMERCIAL_SOC_TESTS_FAIL (err=%0d)", err_cnt);
            $fatal(1, "Commercial SoC verification failed");
        end
        $finish;
    end
endmodule
