`include "uvm_macros.svh"
import uvm_pkg::*;

interface partition_completion;
    bit finished;
endinterface

class partition8_test extends uvm_test;
    `uvm_component_utils(partition8_test)

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    task run_phase(uvm_phase phase);
        virtual partition_completion result;
        phase.raise_objection(this);
        if (!uvm_config_db#(virtual partition_completion)::get(this, "", "result", result))
            `uvm_fatal("CONFIG", "missing partition completion interface")
        wait (result.finished);
        `uvm_info("NEW_UVM_PASS", "C2C ingress, all layers, and C2C egress match the fixed-point reference", UVM_NONE)
        phase.drop_objection(this);
    endtask
endclass

module tb_partition8;
    localparam int USERS = 64;
    localparam int DEPTH = 1024;
`ifdef TAALAS_ALL32_C2C
    localparam int LAYERS = 32;
    localparam int BASE = 0;
`else
    localparam int LAYERS = 8;
    localparam int BASE = 8;
`endif

    bit clk, rst_n, running;
    always #5 clk = ~clk;

`ifdef TAALAS_KV_SG13G2
    initial $display("KV_MODE pipeline=1 sg13=1");
`else
    initial $display("KV_MODE pipeline=1 sg13=0");
`endif

    logic rx_valid, rx_ready, tx_valid, tx_ready;
    logic [127:0] rx_flit, tx_flit;
    logic [11:0] rx_pos, tx_pos;
    logic busy;
    string directory;
    int positions, sent, received, cycle, out_stall, peak;
    int received_user[USERS];
    int accepted_at[USERS * DEPTH], max_latency, latency;
    longint unsigned latency_sum;
    int slot[USERS * DEPTH], pos[USERS * DEPTH];
    logic [127:0] incoming[USERS * DEPTH], outgoing[USERS * DEPTH];
    int observations[LAYERS], max_row[LAYERS];
    bit tx_held;
    logic [139:0] held_tx;

    partition_completion result();
    taalas_hc1_32layer_reticle_top #(.LEGACY_EMBED8(1),
        .NUM_LAYERS_PARAM(LAYERS), .NUM_USERS(USERS), .KV_CONTEXT_DEPTH(DEPTH),
        .KV_ECC_PIPELINE(1'b1), .C2C_PARTITION(1'b1), .LAYER_BASE(BASE)
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .s_axi_awaddr('0), .s_axi_awvalid(1'b0), .s_axi_wdata('0),
        .s_axi_wstrb('0), .s_axi_wvalid(1'b0), .s_axi_bready(1'b1),
        .s_axi_araddr('0), .s_axi_arvalid(1'b0), .s_axi_rready(1'b1),
        .usr_cfg_we_i(1'b0), .usr_cfg_slot_i('0), .usr_cfg_lora_rank_i('0),
        .usr_cfg_lora_alpha_i('0), .usr_cfg_hc2_mode_i(1'b0), .usr_cfg_kv_clear_i(1'b0),
        .usr_req_valid_i('0), .usr_req_tok_id_i('0), .inter_token_cooldown_i('0),
        .usr_pause_i('0), .c2c_ext_en_i(1'b0),
        .c2c_rx_valid_i(rx_valid), .c2c_rx_ready_o(rx_ready),
        .c2c_rx_flit_i(rx_flit), .c2c_rx_tok_pos_i(rx_pos),
        .c2c_tx_valid_o(tx_valid), .c2c_tx_ready_i(tx_ready),
        .c2c_tx_flit_o(tx_flit), .c2c_tx_tok_pos_o(tx_pos), .chip_busy_o(busy)
    );

    initial begin
        uvm_config_db#(virtual partition_completion)::set(null, "*", "result", result);
        run_test();
    end

    initial begin : ingress
        int fd;
        int expected;
        if (!$value$plusargs("VECTORS=%s", directory))
            `uvm_fatal("CONFIG", "missing VECTORS directory")
        fd = $fopen({directory, "/link.hex"}, "r");
        if (!fd || $fscanf(fd, "%d", positions) != 1 || positions < 1 || positions > DEPTH)
            `uvm_fatal("VECTORS", "invalid position count")
        expected = positions * USERS;
        for (int i = 0; i < expected; i++) begin
            if ($fscanf(fd, "%d %d %h %h", slot[i], pos[i], incoming[i], outgoing[i]) != 4 ||
                slot[i] != (17 * (i % USERS) + 3 * (i / USERS)) % USERS ||
                pos[i] != i / USERS)
                `uvm_fatal("VECTORS", $sformatf("invalid link record %0d", i))
        end
        $fclose(fd);
        rx_valid = 0;
        rx_flit = 0;
        rx_pos = 0;
        repeat (6) @(negedge clk);
        rst_n = 1;
        repeat (8) @(negedge clk);
        running = 1;
        for (int i = 0; i < expected; i++) begin
            rx_valid = 1;
            rx_flit = incoming[i];
            rx_pos = 12'(pos[i]);
            do @(posedge clk); while (rx_ready !== 1'b1);
            @(negedge clk);
        end
        rx_valid = 0;
        wait (received == expected);
        repeat (30) @(negedge clk);
        if (sent != expected || busy || !out_stall)
            `uvm_fatal("DRAIN", "missing ingress, drain, or C2C backpressure")
        for (int u = 0; u < USERS; u++)
            if (received_user[u] != positions)
                `uvm_fatal("USER_COUNT", $sformatf("slot %0d retired %0d positions", u, received_user[u]))
        for (int l = 0; l < LAYERS; l++)
            if (observations[l] != expected || max_row[l] != (USERS-1)*DEPTH + positions-1)
                `uvm_fatal("LAYER_COUNT", $sformatf("layer %0d retired %0d, max row %0d", l, observations[l], max_row[l]))
        $display("PARTITION_PASS users=%0d positions=%0d layers=%0d tokens=%0d peak=%0d stalls=%0d cycles=%0d",
                 USERS, positions, LAYERS, received, peak, out_stall, cycle);
        $display("RETIRE_LATENCY tokens=%0d total=%0d max=%0d",received,latency_sum,max_latency);
        result.finished = 1;
    end

    // Repeated pauses exercise head-of-line stability on the inter-die link.
    always @(negedge clk)
        tx_ready <= rst_n && cycle % 509 >= 83 && cycle % 11 != 0;

    always @(posedge clk) if (running) begin
        cycle++;
        if (cycle > (USERS * positions) * (positions + 600))
            `uvm_fatal("TIMEOUT", "partition failed to drain")
        if ($isunknown({rx_ready, tx_valid}))
            `uvm_fatal("C2C_X", "unknown link terminal")
        if (rx_valid && rx_ready) begin
            if (sent >= USERS*positions || rx_pos !== 12'(pos[sent]) ||
                rx_flit !== incoming[sent])
                `uvm_fatal("INGRESS", "accepted unexpected token")
            accepted_at[sent] = cycle;
            sent++;
        end
        if (sent > received && cycle - accepted_at[received] > (2*LAYERS+4)*(DEPTH+600))
            `uvm_fatal("DEADLINE", "oldest accepted token exceeded the test service bound")
        if (sent - received > peak) peak = sent - received;
        if (tx_held && (tx_valid !== 1'b1 || {tx_pos, tx_flit} !== held_tx))
            `uvm_fatal("C2C_STABLE", "egress data changed under backpressure")
        tx_held = tx_valid && !tx_ready;
        held_tx = {tx_pos, tx_flit};
        if (tx_held) out_stall++;
        if (tx_valid && tx_ready) begin
            if (received >= sent || tx_flit !== outgoing[received] ||
                tx_pos !== 12'(pos[received]) || received_user[slot[received]] != pos[received])
                `uvm_fatal("C2C_BITS", $sformatf("egress ordinal %0d received %h/%h expected %h/%h",
                    received, tx_flit, tx_pos, outgoing[received], 12'(pos[received])))
            latency = cycle - accepted_at[received];
            if (latency < LAYERS) `uvm_fatal("EARLY", "impossible retirement latency")
            latency_sum += latency;
            if (latency > max_latency) max_latency = latency;
            received_user[slot[received]]++;
            received++;
            if (received % (64 * USERS) == 0) begin
                $display("PARTITION_PROGRESS tokens=%0d positions_per_user=%0d cycles=%0d", received, received / USERS, cycle);
                $fflush();
            end
        end
    end

    for (genvar l = 0; l < LAYERS; l++) begin : verify_layer
        `include "kv_pipeline_probe.svh"
        `define PART_TILE dut.gen_layer_tiles[l].u_layer_tile
        int fd, owner, position, rope_count, flash_count, beats, req_reads, req_writes, req_row, total_pairs;
        logic [255:0] qkv, rotated, key_word, value_word, flash, expected_layer;
        logic [255:0] keys[USERS][DEPTH], values[USERS][DEPTH];
        initial begin
            wait (running);
            fd = $fopen($sformatf("%s/layer_%02d.hex", directory, l), "r");
            if (!fd) `uvm_fatal("VECTORS", "missing layer reference")
        end
        always @(posedge clk) if (running) begin
            if (`PART_TILE.rope_in_valid) begin
                if ($fscanf(fd, "%d %d %h %h %h %h %h %h", owner, position,
                        qkv, rotated, key_word, value_word, flash, expected_layer) != 8 ||
                    `PART_TILE.slot_id_i !== 6'(owner) || `PART_TILE.token_pos_i !== 12'(position) ||
                    `PART_TILE.qkv_vec_q !== qkv || rope_count != observations[l])
                    `uvm_fatal("LAYER_ROPE_IN", $sformatf("layer %0d token %0d slot=%0d pos=%0d", l, rope_count, owner, position))
                keys[owner][position] = key_word;
                values[owner][position] = value_word;
                rope_count++;
            end
            if (`PART_TILE.rope_out_valid && `PART_TILE.rope_out_vec !== rotated)
                `uvm_fatal("LAYER_ROPE_OUT", $sformatf("layer %0d slot=%0d pos=%0d", l, owner, position))
            if (`PART_TILE.sram_req_valid) begin
                req_row = owner * DEPTH + (`PART_TILE.sram_req_we ? position : req_reads);
                if (`PART_TILE.u_sram_macro.req_row_i !== 16'(req_row) ||
                    `PART_TILE.u_sram_macro.req_bank_i !== 4'(`PART_TILE.sram_req_we ? req_writes : 0))
                    `uvm_fatal("SRAM_ROW", $sformatf("layer %0d expected row %0d", l, req_row))
                if (req_row > max_row[l]) max_row[l] = req_row;
                if (`PART_TILE.sram_req_we) req_writes++;
                else req_reads++;
            end
            if (`PART_TILE.kv_valid) begin
                if (beats > position || `PART_TILE.k_shared_q88 !== keys[owner][beats] ||
                    `PART_TILE.v_shared_q88 !== values[owner][beats] ||
                    `PART_TILE.u_flash_attn.q_heads_i !== {4{rotated}} ||
                    `PART_TILE.kv_last !== (beats == position))
                    `uvm_fatal("KV_BITS", $sformatf("layer %0d slot=%0d pos=%0d history=%0d", l, owner, position, beats))
                beats++;
                total_pairs++;
            end
            if (`PART_TILE.flash_out_valid) begin
                if (`PART_TILE.flash_attn_out !== {4{flash}} ||
                    beats != position + 1 || req_reads != beats || req_writes != 2)
                    `uvm_fatal("FLASH_BITS", $sformatf("layer %0d slot=%0d pos=%0d", l, owner, position))
                flash_count++;
                beats = 0;
                req_reads = 0;
                req_writes = 0;
            end
            if (dut.tile_done_pulse[l]) begin
                if (flash_count != observations[l] + 1 || dut.tile_out_vec[l] !== expected_layer)
                    `uvm_fatal("LAYER_BITS", $sformatf("layer %0d slot=%0d pos=%0d", l, owner, position))
                observations[l]++;
            end
        end
        final begin
            $display("PARTITION_LAYER layer=%0d tokens=%0d kv_pairs=%0d max_row=%0d",
                     l, observations[l], total_pairs, max_row[l]);
            if (fd) $fclose(fd);
        end
        `undef PART_TILE
    end
endmodule
