`include "uvm_macros.svh"

module tb_kv_ecc_boundary;
    import uvm_pkg::*;
    bit clk, rst_n, start_seq, valid, last;
    always #5 clk = !clk;

    logic [255:0] query;
    logic [127:0] key, value;
    logic [1:0] flash_valid, flash_last;
    logic [2:0] step, result_valid;
    logic [127:0] k[2], v[2];
    logic [1023:0] result[3];

    assign flash_valid[0] = valid;
    assign flash_last[0] = last;
    assign k[0] = key;
    assign v[0] = value;
    hc1_kv_ecc_boundary u_boundary (
        .clk(clk), .rst_n(rst_n), .valid_i(valid), .last_i(last),
        .k_i(key), .v_i(value), .valid_o(flash_valid[1]),
        .last_o(flash_last[1]), .k_o(k[1]), .v_o(v[1])
    );

    for (genvar p=0; p<3; p++) begin : variant
        localparam int INPUT = p==0 ? 0 : 1;
        wire [255:0] k_q88, v_q88;
        for (genvar lane=0; lane<16; lane++) begin : convert
            assign k_q88[16*lane+:16] = {{4{k[INPUT][8*lane+7]}}, k[INPUT][8*lane+:8], 4'b0};
            assign v_q88[16*lane+:16] = {{4{v[INPUT][8*lane+7]}}, v[INPUT][8*lane+:8], 4'b0};
        end
        taalas_flash_decode_attention #(
            .HEAD_DIM(16), .GQA_RATIO(4), .ISOLATE_SCORE_INPUTS(p!=2)
        ) dut (
            .clk(clk), .rst_n(rst_n), .start_seq_i(start_seq),
            .kv_valid_i(flash_valid[INPUT]), .kv_last_i(flash_last[INPUT]),
            .q_heads_i({4{query}}), .k_shared_i(k_q88), .v_shared_i(v_q88),
            .scale_log2e_q8_8_i(16'd92), .log2e_scale_en_i(1'b0),
            .step_valid_o(step[p]), .out_valid_o(result_valid[p]), .attn_out_o(result[p]),
            .max_score_o(), .denom_sum_o()
        );
    end

    logic prior_step, prior_result;
    logic [1023:0] prior_word;
    int beats, consumed, sequences;
    always @(posedge clk) begin
        #1;
        if (!rst_n) begin
            prior_step = 0;
            prior_result = 0;
            prior_word = '0;
        end else begin
            if ({flash_valid[1], flash_last[1]} !== {valid, last && valid} ||
                (valid && {k[1], v[1]} !== {key, value}))
                `uvm_fatal("BOUNDARY_WORD", "registered K/V data or framing differs")
            // Equality on every cycle detects dropped, duplicated or
            // misframed beats, including at a boundary with idle bubbles.
            if ({step[1], result_valid[1]} !== {prior_step, prior_result})
                `uvm_fatal("BOUNDARY_CADENCE", $sformatf("got %b expected %b",
                           {step[1],result_valid[1]}, {prior_step,prior_result}))
            if ({step[2], result_valid[2]} !== {step[1], result_valid[1]})
                `uvm_fatal("BOUNDARY_LIVE_CADENCE", "live operands changed sequence cadence")
            if (result_valid[1]) begin
                if (result[1] !== prior_word || result[2] !== prior_word)
                    `uvm_fatal("BOUNDARY_LANES", $sformatf("sequence %0d",sequences))
                sequences++;
            end
            if (step[1]) consumed++;
            prior_step = step[0];
            prior_result = result_valid[0];
            prior_word = result[0];
        end
    end

    function automatic logic [7:0] expand(input int unsigned nibble);
        int unsigned scaled;
        scaled = 16*(nibble & 15);
        expand = (scaled > 127) ? 8'd127 : 8'(scaled);
    endfunction

    task automatic exercise();
        int lens[8] = '{1, 2, 31, 63, 65, 512, 513, 1024};
        repeat (3) @(negedge clk);
        rst_n = 1;
        foreach (lens[s]) begin
            for (int lane=0; lane<16; lane++) query[lane*16+:16] = 16'($urandom());
            start_seq = 1;
            @(negedge clk);
            start_seq = 0;
            for (int i=0; i<lens[s]; i++) begin
                if (s%2 && i%13==7) begin
                    valid = 0;
                    last = 0;
                    repeat (2) @(negedge clk);
                end
                for (int lane=0; lane<16; lane++) begin
                    key[lane*8+:8] = expand($urandom());
                    value[lane*8+:8] = expand($urandom());
                end
                valid = 1;
                last = i==lens[s]-1;
                beats++;
                @(negedge clk);
            end
            valid = 0;
            last = 0;
            wait (sequences==s+1);
            @(negedge clk);
        end
        repeat (4) @(negedge clk);
        if (consumed!=beats || sequences!=$size(lens))
            `uvm_fatal("BOUNDARY_COUNT", $sformatf("input=%0d captured=%0d outputs=%0d",
                       beats,consumed,sequences))
    endtask

    class kv_ecc_boundary_test extends uvm_test;
        `uvm_component_utils(kv_ecc_boundary_test)
        function new(string name, uvm_component parent);
            super.new(name,parent);
        endfunction
        task run_phase(uvm_phase phase);
            phase.raise_objection(this);
            exercise();
            `uvm_info("NEW_UVM_PASS", $sformatf("sequences=%0d pairs=%0d all_64_lanes=exact added_cycles=1",
                      sequences,beats), UVM_NONE)
            phase.drop_objection(this);
        endtask
    endclass

    initial run_test();
    initial begin
        #500000;
        `uvm_fatal("TIMEOUT","KV retiming comparison did not complete")
    end
endmodule
