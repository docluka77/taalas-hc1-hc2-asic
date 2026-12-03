`define KV_FAULT_TILE dut.gen_layer_tiles[l].u_layer_tile
`define KV_FAULT_SRAM `KV_FAULT_TILE.u_sram_macro
if (l == 0) begin : gen_sram_fault
  localparam int FIRST_ROW = 7 * 1024;
  logic [71:0] key_codeword, value_codeword;
  initial begin
    logic [63:0] payload;
    bit sec_dma, rewrite_key, rewrite_value;
    sec_dma = $test$plusargs("KV_SEC_DMA");
    rewrite_key = $test$plusargs("KV_REWRITE_KEY");
    rewrite_value = $test$plusargs("KV_REWRITE_VALUE");
    if (sec_dma || rewrite_key || rewrite_value) begin
      // Wait for the initial K/V pair to be committed, then inject on the
      // next falling edge before either bank accepts its first read.
      do @(posedge clk); while (!v.rst || !`KV_FAULT_SRAM.req_valid_i ||
                                !`KV_FAULT_SRAM.req_we_i || !`KV_FAULT_SRAM.req_bank_i);
      if (`KV_FAULT_SRAM.req_row_i != FIRST_ROW)
        `uvm_fatal("KV_FAULT_ADDRESS", "test stimulus did not reach the first row of slot 7")
      @(negedge clk);
      if (sec_dma) begin
        key_codeword = `KV_FAULT_SRAM.u_key_bank.words[FIRST_ROW] ^ 72'h8;
        value_codeword = `KV_FAULT_SRAM.u_value_bank.words[FIRST_ROW] ^ 72'h800000000000000000;
        force `KV_FAULT_SRAM.u_key_bank.words[FIRST_ROW] = key_codeword;
        force `KV_FAULT_SRAM.u_value_bank.words[FIRST_ROW] = value_codeword;
        // LoRA DMA overlaps this KV read and must stay on the overlay port.
        force `KV_FAULT_TILE.local_dma_hit = 1'b1;
        #1;
        if (`KV_FAULT_TILE.u_lora_overlay.sram_we_i !== 1'b1 ||
            `KV_FAULT_SRAM.req_we_i !== 1'b0)
          `uvm_fatal("KV_DMA", "overlay DMA did not leave the KV read port intact")
        @(posedge clk);
        #1;
        release `KV_FAULT_TILE.local_dma_hit;
        if ({`KV_FAULT_SRAM.resp_valid_o, `KV_FAULT_SRAM.sec_err_o,
             `KV_FAULT_SRAM.ded_err_o} !== 3'b110)
          `uvm_fatal("KV_ECC", "physical SRAM faults did not generate a corrected read")
        @(posedge clk);
        #1;
        if (dut.perf_ecc_sec_cnt !== 16'd1)
          `uvm_fatal("KV_ECC_CSR", "corrected read was missing from the host counter")
        `uvm_info("KV_SEC_DMA", "SRAM corrected both banks under concurrent LoRA DMA", UVM_LOW)
      end else begin
        // Replace a real SRAM codeword with a different, ECC-valid lane.
        // The independent host-vector scoreboard must see the changed data.
        payload = rewrite_key ? `KV_FAULT_SRAM.u_key_bank.words[FIRST_ROW][63:0] :
                                `KV_FAULT_SRAM.u_value_bank.words[FIRST_ROW][63:0];
        payload[63:60] = (payload[63:60] == 0) ? 4'd1 : 4'd0;
        if (rewrite_key) begin
          key_codeword = {taalas_sram_ecc_pkg::secded_encode_72_64(payload), payload};
          force `KV_FAULT_SRAM.u_key_bank.words[FIRST_ROW] = key_codeword;
        end else begin
          value_codeword = {taalas_sram_ecc_pkg::secded_encode_72_64(payload), payload};
          force `KV_FAULT_SRAM.u_value_bank.words[FIRST_ROW] = value_codeword;
        end
      end
    end
  end
end
`undef KV_FAULT_SRAM
`undef KV_FAULT_TILE
