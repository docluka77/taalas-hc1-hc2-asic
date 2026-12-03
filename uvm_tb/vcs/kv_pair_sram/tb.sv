`include "uvm_macros.svh"

module tb_kv_pair_sram;
    import uvm_pkg::*;

    localparam int USERS = 3;
    localparam int DEPTH = 7;
    bit clk = 0;
    always #5 clk = !clk;
    bit rst_n, append, clear;
    bit [1:0] slot;
    bit [63:0] key, value;
    wire req_valid, req_we, req_bank, resp_valid, kv_valid, kv_last, sec, ded;
    wire [4:0] row;
    wire [63:0] wdata, resp_key, resp_value;
    wire [127:0] k_int8, v_int8;

    taalas_hc1_kv_ring #(.MAX_USERS(USERS), .CONTEXT_DEPTH(DEPTH)) ring (
        .clk(clk), .rst_n(rst_n), .slot_id_i(slot), .append_i(append), .clear_i(clear),
        .key_i(key), .value_i(value), .req_valid_o(req_valid), .req_we_o(req_we),
        .req_bank_o(req_bank), .req_row_o(row), .req_wdata_o(wdata),
        .resp_valid_i(resp_valid), .resp_k_i(resp_key), .resp_v_i(resp_value),
        .kv_valid_o(kv_valid), .kv_last_o(kv_last), .k_dequant_o(k_int8),
        .v_dequant_o(v_int8)
    );
    taalas_kv_pair_sram #(.ROWS(USERS*DEPTH)) sram (
        .clk(clk), .rst_n(rst_n), .req_valid_i(req_valid), .req_we_i(req_we),
        .req_bank_i(req_bank), .req_row_i(row), .req_wdata_i(wdata),
        .resp_valid_o(resp_valid), .resp_k_o(resp_key), .resp_v_o(resp_value),
        .sec_err_o(sec), .ded_err_o(ded)
    );

    class kv_pair_test extends uvm_test;
        `uvm_component_utils(kv_pair_test)
        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        bit [63:0] keys[USERS][DEPTH], values[USERS][DEPTH];
        int cursor[USERS], length[USERS];
        int pairs, corrected, rejected;

        function automatic bit [127:0] dequant(bit [63:0] word);
            int unsigned n;
            for (int lane = 0; lane < 16; lane++) begin
                n = 16 * int'(word[4*lane+:4]);
                dequant[8*lane+:8] = 8'((n > 127) ? 127 : n);
            end
        endfunction

        task automatic append_and_check(int user, bit [63:0] k, bit [63:0] v,
                                        bit [71:0] k_flip = 0, bit [71:0] v_flip = 0,
                                        bit expect_sec = 0, bit expect_ded = 0);
            int index = cursor[user];
            int address = user*DEPTH + index;
            bit [63:0] expected_key, expected_value;
            bit fault_row;
            keys[user][index] = k;
            values[user][index] = v;
            cursor[user] = (index == DEPTH - 1) ? 4 : index + 1;
            if (length[user] < DEPTH) length[user]++;

            @(negedge clk);
            slot = 2'(user);
            key = k;
            value = v;
            append = 1;
            @(negedge clk);
            append = 0;
            for (int bank = 0; bank < 2; bank++) begin
                if ({req_valid, req_we, req_bank, row, wdata, kv_valid} !==
                    {2'b11, 1'(bank), 5'(address), (bank ? v : k), 1'b0})
                    `uvm_fatal("KV_WRITE", $sformatf("slot=%0d row=%0d bank=%0d", user, index, bank))
                @(negedge clk);
            end
            if (k_flip != 0) sram.u_key_bank.words[address] ^= k_flip;
            if (v_flip != 0) sram.u_value_bank.words[address] ^= v_flip;
            for (int n = 0; n < length[user]; n++) begin
                fault_row = n == index;
                expected_key = (fault_row && expect_ded) ? 0 : keys[user][n];
                expected_value = (fault_row && expect_ded) ? 0 : values[user][n];
                if ({req_valid, req_we, req_bank, row} !== {3'b100, 5'(user*DEPTH+n)})
                    `uvm_fatal("KV_ADDRESS", $sformatf("slot=%0d row=%0d", user, n))
                @(negedge clk);
                if ({kv_valid, kv_last, sec, ded} !==
                    {1'b1, (n == length[user]-1), (fault_row && expect_sec), (fault_row && expect_ded)} ||
                    resp_key !== expected_key || resp_value !== expected_value ||
                    k_int8 !== dequant(expected_key) || v_int8 !== dequant(expected_value))
                    `uvm_fatal("KV_RESPONSE", $sformatf("slot=%0d row=%0d key_xor=%h value_xor=%h", user, n, k_flip, v_flip))
                pairs++;
                corrected += int'(sec);
                rejected += int'(ded);
            end
            @(negedge clk);
            if ({req_valid, kv_valid, kv_last, sec, ded} !== '0)
                `uvm_fatal("KV_IDLE", "stray response or ECC status after the last row")
        endtask

        task automatic clear_user(int user);
            @(negedge clk);
            slot = 2'(user);
            clear = 1;
            @(negedge clk);
            clear = 0;
            cursor[user] = 0;
            length[user] = 0;
        endtask

        task run_phase(uvm_phase phase);
            bit [71:0] flip;
            phase.raise_objection(this);
            repeat (2) @(negedge clk);
            rst_n = 1;
            for (int i = 0; i < 11; i++) begin
                append_and_check(2, {$urandom(), $urandom()}, {$urandom(), $urandom()});
                append_and_check(0, {$urandom(), $urandom()}, {$urandom(), $urandom()});
            end
            clear_user(0);
            append_and_check(0, 64'hfedc_ba98_7654_3210, 64'h0123_4567_89ab_cdef);
            append_and_check(2, 64'h7654_3210_fedc_ba98, 64'h89ab_cdef_0123_4567);

            // Each one- and two-bit mask in both 72-bit physical banks.
            // Logical clear keeps the old SRAM cells but resets the next append.
            for (int first = 0; first < 72; first++) begin
                flip = 72'd1 << first;
                for (int bank = 0; bank < 2; bank++) begin
                    clear_user(1);
                    append_and_check(1, 64'hfedc_ba98_7654_3210, 64'h0123_4567_89ab_cdef,
                                     bank ? 72'd0 : flip, bank ? flip : 72'd0, 1, 0);
                end
                for (int second = first+1; second < 72; second++) begin
                    flip = (72'd1 << first) | (72'd1 << second);
                    for (int bank = 0; bank < 2; bank++) begin
                        clear_user(1);
                        append_and_check(1, 64'hfedc_ba98_7654_3210, 64'h0123_4567_89ab_cdef,
                                         bank ? 72'd0 : flip, bank ? flip : 72'd0, 0, 1);
                    end
                end
            end

            @(negedge clk);
            rst_n = 0;
            repeat (2) @(negedge clk);
            rst_n = 1;
            foreach (cursor[u]) begin
                cursor[u] = 0;
                length[u] = 0;
            end
            append_and_check(2, 64'h1, 64'h2);
            if (corrected != 144 || rejected != 5112)
                `uvm_fatal("KV_COVERAGE", "incomplete ECC mask sweep")
            `uvm_info("NEW_UVM_PASS", $sformatf("pairs=%0d corrected=%0d rejected=%0d",
                      pairs, corrected, rejected), UVM_NONE)
            phase.drop_objection(this);
        endtask
    endclass

    initial run_test();
    initial begin
        #1000000;
        `uvm_fatal("TIMEOUT", "KV bank regression watchdog")
    end
endmodule
