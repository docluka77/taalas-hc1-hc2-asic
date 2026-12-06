// Included once per HC1 tile in the configured top-level UVM benches.
// Use the actual SRAM pair ports and Flash inputs, independent of the banks.
`define KV_CAD_TILE dut.gen_layer_tiles[l].u_layer_tile
bit kv_request_q, kv_response_q, kv_flash_q, kv_dot_q;
int kv_reads, kv_beats;

initial begin
    if (`KV_CAD_TILE.KV_ECC_PIPELINE !== 1'b1 || `KV_CAD_TILE.u_flash_attn.PIPELINE_SCORE !== 1'b1)
        `uvm_fatal("KV_MODE", $sformatf("layer %0d did not instantiate the KV and Flash pipelines", l))
end

always @(posedge clk or negedge `KV_CAD_TILE.rst_n) begin
    if (!`KV_CAD_TILE.rst_n) begin
        kv_request_q = 0;
        kv_response_q = 0;
        kv_flash_q = 0;
        kv_dot_q = 0;
        kv_reads = 0;
        kv_beats = 0;
    end else begin
        if (`KV_CAD_TILE.u_sram_macro.resp_valid_o !== kv_request_q ||
            `KV_CAD_TILE.u_flash_attn.kv_valid_i !== kv_response_q)
            `uvm_fatal("KV_CADENCE",
                $sformatf("layer %0d expected synchronous SRAM plus a one-cycle ECC boundary", l))
        if (`KV_CAD_TILE.u_flash_attn.score_valid !== kv_flash_q ||
            `KV_CAD_TILE.u_flash_attn.valid_s1_q !== kv_dot_q)
            `uvm_fatal("FLASH_CADENCE",
                $sformatf("layer %0d Flash dot and score stages must advance one beat per cycle", l))
        kv_dot_q = kv_flash_q;
        kv_flash_q = `KV_CAD_TILE.u_flash_attn.kv_valid_i;
        kv_request_q = `KV_CAD_TILE.u_sram_macro.req_valid_i && !`KV_CAD_TILE.u_sram_macro.req_we_i;
        kv_response_q = `KV_CAD_TILE.u_sram_macro.resp_valid_o;
        if (kv_request_q) kv_reads++;
        if (`KV_CAD_TILE.u_flash_attn.kv_valid_i) kv_beats++;
    end
end

final $display("KV_CADENCE layer=%0d reads=%0d beats=%0d", l, kv_reads, kv_beats);
`undef KV_CAD_TILE
