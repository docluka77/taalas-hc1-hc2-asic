`include "uvm_macros.svh"

module tb_kv_ded;
    import uvm_pkg::*;
`ifdef RETICLE
    localparam int LAYERS = 32, SLOT_W = 6;
`else
    localparam int LAYERS = 4, SLOT_W = 3;
`endif
    localparam int BAD_SLOT = (1 << SLOT_W) - 1;
`ifdef LIVE_SLOT_TEST
    localparam int LIVE_ROWS=`LIVE_SLOT_TEST;
    localparam int SEED_COUNT=63+LIVE_ROWS, CLEAR_BOUNDARY=SEED_COUNT+4;
    localparam int TOTAL=SEED_COUNT+69, PREPOP=SEED_COUNT-16;
    localparam int ROW=BAD_SLOT*1024+(LIVE_ROWS>511 ? 511 : 7);
`elsif DEEP_SLOT_TEST
    localparam int SEED_COUNT=64, CLEAR_BOUNDARY=68, TOTAL=133;
    localparam int ROW=BAD_SLOT*1024+511;
    localparam int PREPOP=48;
    logic [127:0] history[0:699*32-1];
    bit load_snapshot;
    bit [31:0] loaded;
    int verified_reads[32];
`else
    localparam int PREPOP=0;
    localparam int ROW = BAD_SLOT * 1024;
    localparam int SEED_COUNT = 16, CLEAR_BOUNDARY = 20, TOTAL = 23;
`endif
    localparam bit [3:0] DED_FLIT = 4'b1001;

    bit clk, rst_n;
    always #5 clk = !clk;

    bit aw, ar, rready, native_clear;
    bit [15:0] waddr, raddr;
    bit [31:0] wdata;
    wire awready, wready, bvalid, arready, rvalid;
    wire [31:0] rdata;
    wire sampled, ded, clear_busy;
    wire [SLOT_W-1:0] owner;
    wire [11:0] position;
    wire [19:0] sampled_id;

`ifdef TAALAS_KV_PIPELINE_TEST
 localparam bit KV_PIPELINE = 1'b1;
 `ifdef TAALAS_KV_SG13G2
 localparam bit KV_SG13 = 1'b1;
 `else
 localparam bit KV_SG13 = 1'b0;
 `endif
 initial $display("KV_MODE pipeline=%0d sg13=%0d", KV_PIPELINE, KV_SG13);
`else
 localparam bit KV_PIPELINE = 1'b0;
`endif
`ifdef RETICLE
    taalas_hc1_32layer_reticle_top #(.LEGACY_EMBED8(1),.NUM_USERS(64), .KV_ECC_PIPELINE(KV_PIPELINE)) dut(
        .usr_cfg_we_i(native_clear), .usr_cfg_slot_i(SLOT_W'(BAD_SLOT)),
        .usr_cfg_lora_rank_i('0), .usr_cfg_lora_alpha_i(16'd256),
        .usr_cfg_hc2_mode_i(1'b0), .usr_cfg_kv_clear_i(native_clear),
        .usr_req_valid_i('0), .usr_req_tok_id_i('0), .usr_pause_i('0),
        .inter_token_cooldown_i('0),
`else
    taalas_hc1_chip_top #(.LEGACY_EMBED8(1),.KV_ECC_PIPELINE(KV_PIPELINE)) dut(
`endif
        .clk(clk), .rst_n(rst_n),
        .s_axi_awvalid(aw), .s_axi_wvalid(aw), .s_axi_awready(awready),
        .s_axi_wready(wready), .s_axi_awaddr(waddr), .s_axi_wdata(wdata),
        .s_axi_wstrb(4'hf), .s_axi_bvalid(bvalid), .s_axi_bready(1'b1),
        .s_axi_arvalid(ar), .s_axi_araddr(raddr), .s_axi_arready(arready),
        .s_axi_rvalid(rvalid), .s_axi_rdata(rdata), .s_axi_rready(rready),
        .c2c_ext_en_i(1'b0), .c2c_rx_valid_i(1'b0), .c2c_rx_flit_i('0),
        .c2c_tx_ready_i(1'b1), .token_sampled_pulse_o(sampled),
        .last_sampled_token_o(sampled_id), .sampled_ecc_ded_o(ded),
        .sampled_user_slot_o(owner), .sampled_user_tok_pos_o(position),
        .kv_clear_busy_o(clear_busy)
    );

    int slots[TOTAL], positions[TOTAL], faults[TOTAL];
    logic [19:0] tokens[TOTAL], samples[TOTAL];
    logic [255:0] layer_ref[TOTAL][LAYERS];
    logic [127:0] flit_ref[TOTAL][LAYERS];
    int retired, issued, popped, fault_layer, clear_count, ded_rows;
    int layer_tokens[LAYERS], reads[LAYERS], writes[LAYERS];
    bit fault_value, inject, remove_fault, installed, released_fault;
    bit read_block_exercised, clear_in_flight, queued_during_clear;

    always @(posedge clk) if (rst_n) begin
        if (dut.tok_in_valid && dut.tok_in_ready) begin
            if (issued >= TOTAL || dut.queued_slot !== SLOT_W'(slots[issued]) ||
                dut.queued_pos !== 12'(positions[issued]) || dut.tok_in_id !== tokens[issued])
                `uvm_fatal("ISSUE", $sformatf("wrong request at ordinal %0d", issued))
            if (issued >= CLEAR_BOUNDARY && (clear_busy || clear_count != 1))
                `uvm_fatal("CLEAR_FENCE", "recovery request escaped the clear barrier")
            issued++;
        end
        if (dut.clear_apply) begin
            if (dut.clear_slot !== SLOT_W'(BAD_SLOT) || retired != CLEAR_BOUNDARY)
                `uvm_fatal("CLEAR_ORDER", "wrong slot or clear overlapped active history")
            clear_count++;
        end
        if (sampled) begin
            if (retired >= issued || !dut.tok_out_ready ||
                {owner,position,ded} !== {SLOT_W'(slots[retired]),12'(positions[retired]),(faults[retired] != 0)} ||
                sampled_id !== (faults[retired] != 0 ? 20'd0 : samples[retired]))
                `uvm_fatal("RETIRE", $sformatf("ordinal=%0d slot=%0d pos=%0d ded=%b token=%h",
                           retired, owner, position, ded, sampled_id))
            retired++;
`ifdef LIVE_SLOT_TEST
            if(retired%32==0 || retired==SEED_COUNT || ded || retired==TOTAL) begin
                $display("LIVE_PROGRESS retired=%0d slot=%0d pos=%0d ded=%0b",retired,owner,position,ded);
                $fflush();
            end
`endif
        end else if (ded !== 1'b0) begin
            `uvm_fatal("DED_VALID", "error status without a retirement")
        end
    end

    for (genvar l=0; l<LAYERS; l++) begin : layer_probe
`ifdef TAALAS_KV_PIPELINE_TEST
    `include "kv_pipeline_probe.svh"
`endif
        `define DED_TILE dut.gen_layer_tiles[l].u_layer_tile
        `define DED_SRAM `DED_TILE.u_sram_macro
`ifdef TAALAS_KV_SG13G2
        // Flip the low data bits inside the selected vendor RAM. The
        // companion masked ECC macro is intentionally left untouched.
        `define LOW_CELL u_physical.gen_depth[ROW/8192].gen_data[0].u_macro.i_SRAM_1P_behavioral.memory[ROW%8192]
        `define FAULT_KEY `DED_SRAM.u_key_bank.`LOW_CELL
        `define FAULT_VALUE `DED_SRAM.u_value_bank.`LOW_CELL
        logic [31:0] changed_key, changed_value;
`else
        `define FAULT_KEY `DED_SRAM.u_key_bank.words[ROW]
        `define FAULT_VALUE `DED_SRAM.u_value_bank.words[ROW]
        logic [71:0] changed_key, changed_value;
`endif
`ifdef DEEP_SLOT_TEST
        // While the tile is idle, load the snapshot through its SRAM
        // write port. The normal RTL generates the ECC check bits.
        logic [15:0] warm_row;
        logic [63:0] warm_data;
        bit warm_bank;
        initial begin
            wait(load_snapshot);
            force `DED_SRAM.req_valid_i=1'b1;
            force `DED_SRAM.req_we_i=1'b1;
            force `DED_SRAM.req_bank_i=warm_bank;
            force `DED_SRAM.req_row_i=warm_row;
            force `DED_SRAM.req_wdata_i=warm_data;
            for(int i=0;i<699;i++) begin
                if($isunknown(history[32*i+l])) `uvm_fatal("SNAPSHOT","short KV history")
                warm_row=63*1024+i;
                warm_data=history[32*i+l][63:0];warm_bank=0;
                @(negedge clk);
                warm_data=history[32*i+l][127:64];warm_bank=1;
                @(negedge clk);
            end
            release `DED_SRAM.req_valid_i;
            release `DED_SRAM.req_we_i;
            release `DED_SRAM.req_bank_i;
            release `DED_SRAM.req_row_i;
            release `DED_SRAM.req_wdata_i;
            force `DED_TILE.u_kv_cache_mgr.write_pos_q[63]=10'd699;
            force `DED_TILE.u_kv_cache_mgr.slot_length_q[63]=11'd699;
            @(negedge clk);
            release `DED_TILE.u_kv_cache_mgr.write_pos_q[63];
            release `DED_TILE.u_kv_cache_mgr.slot_length_q[63];
            loaded[l]=1;
        end
        always @(posedge clk) if(rst_n && `DED_SRAM.resp_valid_o) begin
            int t,r;
            t=layer_tokens[l];
            if(t==0 || t==SEED_COUNT || t==SEED_COUNT+2) begin
                r=verified_reads[l];
                if(r<699) begin
                    if(t==SEED_COUNT && l==fault_layer && r==511) begin
                        if(`DED_SRAM.ded_err_o!==1'b1)
                            `uvm_fatal("ROW_DED","missing double-bit response")
                    end else if({`DED_SRAM.ded_err_o,`DED_SRAM.sec_err_o,`DED_SRAM.resp_v_o,`DED_SRAM.resp_k_o}!=={2'b0,history[r*32+l]})
                        `uvm_fatal("SNAPSHOT_READ",$sformatf("t=%0d l=%0d row=%0d",t,l,r))
                end
                verified_reads[l]++;
            end
        end
`endif
        initial begin
            wait (inject);
            if (l == fault_layer) begin
                if (fault_value) begin
                    changed_value = `FAULT_VALUE ^ 2'b11;
                    force `FAULT_VALUE = changed_value;
                end else begin
                    changed_key = `FAULT_KEY ^ 2'b11;
                    force `FAULT_KEY = changed_key;
                end
                installed = 1;
                wait (remove_fault);
                if (fault_value) release `FAULT_VALUE;
                else release `FAULT_KEY;
                released_fault = 1;
            end
        end
        always @(posedge clk) if (rst_n) begin
            int t, p, expected_row;
            bit marker, bypass_kv;
            logic [127:0] flit;
            logic [23:0] header;
            t = layer_tokens[l];
            p = positions[t];
            marker = (faults[t] != 0) && l >= fault_layer;
            bypass_kv = marker && (l > fault_layer || faults[t] == 2);
            if (`DED_TILE.sram_req_valid
`ifdef DEEP_SLOT_TEST
                && loaded[l]
`endif
            ) begin
                expected_row = slots[t]*1024 + (`DED_TILE.sram_req_we ? p : reads[l]);
                if (t >= issued || bypass_kv || int'(`DED_SRAM.req_row_i) !== expected_row)
                    `uvm_fatal("KV_ADDRESS", $sformatf("layer=%0d ordinal=%0d", l, t))
                if (`DED_TILE.sram_req_we) writes[l]++;
                else reads[l]++;
            end
            if (`DED_TILE.ecc_ded_pulse_o) begin
                if (l != fault_layer || t != SEED_COUNT)
                    `uvm_fatal("DED_SOURCE", $sformatf("layer=%0d ordinal=%0d", l, t))
                ded_rows++;
            end
            if (`DED_TILE.noc_out_valid_o && `DED_TILE.noc_out_ready_i) begin
                flit = `DED_TILE.noc_out_flit_o;
                if (t >= issued || writes[l] != (bypass_kv ? 0 : 2) ||
                    reads[l] != (bypass_kv ? 0 : p+1))
                    `uvm_fatal("KV_COUNT", $sformatf("layer=%0d ordinal=%0d writes=%0d reads=%0d",
                               l, t, writes[l], reads[l]))
                if (marker) begin
                    header = {DED_FLIT, 2'b0, 6'(l), 6'(l+1), 6'(slots[t])};
                    if (flit !== {header, header[23:16]^header[15:8]^header[7:0]^8'h5a, 96'd0} ||
                        dut.tile_out_vec[l] !== 256'd0)
                        `uvm_fatal("DED_FLIT", $sformatf("layer=%0d ordinal=%0d flit=%h", l, t, flit))
                end else if (flit !== flit_ref[t][l] || dut.tile_out_vec[l] !== layer_ref[t][l]) begin
                    `uvm_fatal("CLEAN_BITS", $sformatf("layer=%0d ordinal=%0d", l, t))
                end
`ifdef DEEP_SLOT_TEST
                if(verified_reads[l]!=((t==0 || t==SEED_COUNT || t==SEED_COUNT+2) && !bypass_kv ? p+1 : 0))
                    `uvm_fatal("SNAPSHOT_COUNT","incomplete deep reads")
                verified_reads[l]=0;
`endif
                layer_tokens[l]++;
                writes[l] = 0;
                reads[l] = 0;
            end
        end
        `undef FAULT_KEY
        `undef FAULT_VALUE
`ifdef TAALAS_KV_SG13G2
        `undef LOW_CELL
`endif
        `undef DED_SRAM
        `undef DED_TILE
    end

    task automatic write_csr(input bit [15:0] address, input bit [31:0] data);
        @(negedge clk);
        waddr = address;
        wdata = data;
        aw = 1;
        @(posedge clk);
        if ({awready,wready} !== 2'b11) `uvm_fatal("AXI_AW", "write was not accepted")
        @(negedge clk);
        aw = 0;
        if (bvalid !== 1'b1) `uvm_fatal("AXI_B", "missing write response")
        @(negedge clk);
    endtask

    task automatic read_csr(input bit [15:0] address, input int hold_cycles,
                           output logic [31:0] data);
        @(negedge clk);
        raddr = address;
        ar = 1;
        @(posedge clk);
        if (arready !== 1'b1) `uvm_fatal("AXI_AR", "read was not accepted")
        @(negedge clk);
        ar = 0;
        if (rvalid !== 1'b1) `uvm_fatal("AXI_R", "missing read response")
        data = rdata;
        repeat (hold_cycles) begin
            @(negedge clk);
            if ({rvalid,rdata} !== {1'b1,data}) `uvm_fatal("AXI_R_HOLD", "read response changed")
        end
        rready = 1;
        @(negedge clk);
        rready = 0;
    endtask

    task automatic submit(input int t);
        if(t>0) wait(issued>=t);
        write_csr('h0c, ((slots[t] >> 3) << 24) | (positions[t] << 4) | (slots[t] & 7));
        write_csr('h20, 32'(tokens[t]));
    endtask

    task automatic pop_result(input int t);
        logic [31:0] data, expected;
        wait (retired > t);
        if (faults[t] != 0)
            expected = {1'b1,5'd0,6'(slots[t]),8'd0,12'(positions[t])};
        else
            expected = {6'd0,(SLOT_W>3 ? 6'(slots[t]) : 6'd0),samples[t]};
        read_csr('h24, faults[t] != 0 ? 5 : 0, data);
        if (data !== expected) `uvm_fatal("FIFO_RESULT", $sformatf("ordinal=%0d got=%h want=%h", t,data,expected))
        popped++;
    endtask

    task automatic exercise();
        int fd;
        string path;
        logic [31:0] data;
        if (!$value$plusargs("GOLD=%s", path) ||
            !$value$plusargs("FAULT_LAYER=%d", fault_layer) || fault_layer < 0 || fault_layer >= LAYERS)
            `uvm_fatal("CONFIG", "reference and fault layer required")
        fault_value = $test$plusargs("FAULT_VALUE");
        fd = $fopen(path,"r");
        for (int t=0; t<TOTAL; t++) begin
            if ($fscanf(fd,"%d %d %h %h %d",slots[t],positions[t],tokens[t],samples[t],faults[t]) != 5)
                `uvm_fatal("VECTOR", "missing token record")
            for (int l=0; l<LAYERS; l++)
                if ($fscanf(fd,"%h %h",layer_ref[t][l],flit_ref[t][l]) != 2)
                    `uvm_fatal("VECTOR", "missing layer record")
        end
        $fclose(fd);
        repeat (4) @(negedge clk);
        rst_n = 1;
`ifdef DEEP_SLOT_TEST
        if(!$value$plusargs("HISTORY=%s",path)) `uvm_fatal("CONFIG","missing history")
        $readmemh(path,history);
        if($test$plusargs("BAD_NEIGHBOR")) layer_ref[TOTAL-2][31][53]^=1;
        repeat(8) @(negedge clk);
        load_snapshot=1;
        wait(&loaded);
        @(negedge clk);
`endif
        fork
            begin for(int t=0;t<SEED_COUNT;t++) submit(t);end
            begin for(int t=0;t<PREPOP;t++) pop_result(t);end
        join
        wait (retired == SEED_COUNT);
        @(negedge clk);
        inject = 1;
        wait (installed);
        for (int t=SEED_COUNT; t<CLEAR_BOUNDARY; t++) submit(t);
        wait (dut.link_valid[LAYERS] && !dut.link_ready[LAYERS] &&
              dut.link_flit[LAYERS][127:124] == DED_FLIT);
        repeat (16) @(negedge clk);
        if (retired != SEED_COUNT) `uvm_fatal("FIFO_FULL", "DED retired into a full FIFO")
        read_block_exercised = 1;
        pop_result(PREPOP);
        wait (retired > SEED_COUNT && issued == CLEAR_BOUNDARY);
        @(negedge clk);
        remove_fault = 1;
        wait (released_fault);
        if (retired == CLEAR_BOUNDARY) `uvm_fatal("CLEAR_STIM", "clear did not overlap traffic")
        clear_in_flight = 1;
        if ($test$plusargs("NATIVE_CLEAR")) begin
            native_clear = 1;
            @(negedge clk);
            native_clear = 0;
        end else begin
            write_csr('h0c, ((BAD_SLOT >> 3) << 24) | (1 << 16) | (BAD_SLOT & 7));
        end
        wait (clear_busy);
        read_csr('h08, 0, data);
        if (!data[10]) `uvm_fatal("CLEAR_STATUS", "pending clear missing from CSR")
        submit(CLEAR_BOUNDARY);
        if (!clear_busy) `uvm_fatal("CLEAR_STIM", "post-clear request was not queued behind the fence")
        queued_during_clear = 1;
        fork
            begin
                for (int t=CLEAR_BOUNDARY+1; t<TOTAL; t++) submit(t);
            end
            begin
                for (int t=PREPOP+1; t<TOTAL; t++) pop_result(t);
            end
        join
        read_csr('h24, 0, data);
        if (data !== 32'd0) `uvm_fatal("FIFO_DRAIN", "extra result after expected drain")
        read_csr('h38, 0, data);
        if (data !== 32'h0001_0000) `uvm_fatal("ECC_COUNTER", $sformatf("expected one bad row, got %h",data))
        if (retired != TOTAL || popped != TOTAL || issued != TOTAL ||
            clear_count != 1 || ded_rows != 1 || clear_busy ||
            !read_block_exercised || !clear_in_flight || !queued_during_clear)
            `uvm_fatal("COVERAGE", "missing retirement, DED row, backpressure or slot recovery")
        foreach (layer_tokens[l]) if (layer_tokens[l] != TOTAL)
            `uvm_fatal("COVERAGE", $sformatf("incomplete layer %0d", l))
    endtask

    class kv_ded_test extends uvm_test;
        `uvm_component_utils(kv_ded_test)
        function new(string name, uvm_component parent);
            super.new(name,parent);
        endfunction
        task run_phase(uvm_phase phase);
            phase.raise_objection(this);
            exercise();
            `uvm_info("NEW_UVM_PASS", $sformatf("layers=%0d fault_layer=%0d value_bank=%b retired=%0d ded_tokens=2 recovered=2",
                      LAYERS,fault_layer,fault_value,retired), UVM_NONE)
            phase.drop_objection(this);
        endtask
    endclass

    initial run_test();
    initial begin
`ifdef LIVE_SLOT_TEST
        #1000000000;
`else
        #5000000;
`endif
        `uvm_fatal("WATCHDOG", $sformatf("issued=%0d retired=%0d popped=%0d clear=%0d",
                   issued,retired,popped,clear_count))
    end
endmodule
