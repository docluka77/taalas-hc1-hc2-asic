module kv_macro_case #(
    parameter int ROWS = 1024,
    localparam int ROW_W = $clog2(ROWS)
) (input logic clk, output bit passed);
    bit rst_n, req_valid, req_we, req_bank;
    logic [ROW_W-1:0] row;
    logic [63:0] wdata;
    wire ref_valid, ref_sec, ref_ded, dut_valid, dut_sec, dut_ded;
    wire [63:0] ref_k, ref_v, dut_k, dut_v;
    int addresses[$];
    int cycles, pairs;

    taalas_kv_pair_sram #(.ROWS(ROWS)) ref_pair (
        .clk(clk), .rst_n(rst_n), .req_valid_i(req_valid), .req_we_i(req_we),
        .req_bank_i(req_bank), .req_row_i(row), .req_wdata_i(wdata),
        .resp_valid_o(ref_valid), .resp_k_o(ref_k), .resp_v_o(ref_v),
        .sec_err_o(ref_sec), .ded_err_o(ref_ded)
    );
    taalas_kv_pair_sram_sky130 #(.ROWS(ROWS)) dut_pair (
        .clk(clk), .rst_n(rst_n), .req_valid_i(req_valid), .req_we_i(req_we),
        .req_bank_i(req_bank), .req_row_i(row), .req_wdata_i(wdata),
        .resp_valid_o(dut_valid), .resp_k_o(dut_k), .resp_v_o(dut_v),
        .sec_err_o(dut_sec), .ded_err_o(dut_ded)
    );

    function automatic logic [63:0] word(int address, bit bank);
        word = (64'h9e37_79b9_7f4a_7c15 * 64'(address + 1)) ^
               (bank ? 64'hfedc_ba98_7654_3210 : 64'h0123_4567_89ab_cdef);
    endfunction

    task automatic request(
        bit valid, bit write, bit bank, int address, logic [63:0] data,
        bit expect_sec = 0, bit expect_ded = 0
    );
        bit read;
        logic [63:0] good_k, good_v;
        logic [130:0] held_response;
        @(negedge clk);
        held_response = {dut_valid, dut_sec, dut_ded, dut_k, dut_v};
        req_valid = valid;
        req_we = write;
        req_bank = bank;
        row = ROW_W'(address);
        wdata = data;
        read = rst_n && valid && !write;
        good_k = read ? word(address, 0) : 64'd0;
        good_v = read ? word(address, 1) : 64'd0;
        #1;
        if ({dut_valid, dut_sec, dut_ded, dut_k, dut_v} !== held_response)
            $fatal(1, "Prior response changed before capture rows=%0d next_address=%0d", ROWS, address);
        @(posedge clk);
        // Sample after the macro's rising-edge nonblocking assignment.
        #1;
        cycles++;
        pairs += int'(read);
        if ({ref_valid, ref_sec, ref_ded, ref_k, ref_v} !==
            {read, 2'b00, good_k, good_v})
            $fatal(1, "Reference rows=%0d address=%0d cycle=%0d", ROWS, address, cycles);
        if ({dut_valid, dut_sec, dut_ded, dut_k, dut_v} !==
            {read, expect_sec, expect_ded, (expect_ded ? 64'd0 : good_k),
             (expect_ded ? 64'd0 : good_v)})
            $fatal(1, "Macro rows=%0d address=%0d cycle=%0d got valid/sec/ded=%0b/%0b/%0b K/V=%016h/%016h",
                   ROWS, address, cycles, dut_valid, dut_sec, dut_ded, dut_k, dut_v);
    endtask

    initial begin
        for (int base = 0; base < ROWS; base += 1024) begin
            int last_row;
            last_row = (base + 1024 < ROWS) ? base + 1023 : ROWS - 1;
            addresses.push_back(base);
            if (last_row != base)
                addresses.push_back(last_row);
        end
        repeat (2) @(negedge clk);
        rst_n = 1;
        foreach (addresses[i]) begin
            request(1, 1, 0, addresses[i], word(addresses[i], 0));
            request(1, 1, 1, addresses[i], word(addresses[i], 1));
        end
        // The request for the next depth slice appears before the old
        // result has been consumed. A combinational/live-address mux
        // cannot return the correct sequence for these consecutive reads.
        foreach (addresses[i]) begin
            request(1, 0, 0, addresses[i], 0);
            request(1, 0, 0, addresses[addresses.size() - 1 - i], 0);
        end
        request(0, 0, 0, 0, 0);

        // Inject faults independently into the vendor macro model's data
        // and parity arrays. The logical-bank reference remains clean.
        dut_pair.u_key_bank.gen_depth[0].u_data.mem[0] ^= 64'h1;
        request(1, 0, 0, 0, 0, 1, 0);
        dut_pair.u_key_bank.gen_depth[0].u_ecc.mem[0] ^= 8'h80;
        request(1, 0, 0, 0, 0, 0, 1);
        dut_pair.u_key_bank.gen_depth[0].u_data.mem[0] ^= 64'h1;
        dut_pair.u_key_bank.gen_depth[0].u_ecc.mem[0] ^= 8'h80;
        dut_pair.u_value_bank.gen_depth[0].u_ecc.mem[0] ^= 8'h80;
        request(1, 0, 0, 0, 0, 1, 0);
        dut_pair.u_value_bank.gen_depth[0].u_ecc.mem[0] ^= 8'h80;

        // Reset suppresses requests while preserving the data arrays.
        @(negedge clk);
        rst_n = 0;
        request(1, 1, 1, 0, ~word(0, 1));
        request(1, 0, 0, 0, 0);
        @(negedge clk);
        rst_n = 1;
        request(1, 0, 0, 0, 0);
        request(1, 0, 0, ROWS - 1, 0);
        request(0, 0, 0, 0, 0);
        $display("KV_MACRO_CASE rows=%0d cycles=%0d checked_pairs=%0d", ROWS, cycles, pairs);
        passed = 1;
    end
endmodule

module tb_kv_macro;
    bit clk;
    wire single_pass, cascade_pass, full_pass;
    always #5 clk = !clk;
    kv_macro_case #(.ROWS(1024)) single_slice(clk, single_pass);
    kv_macro_case #(.ROWS(2049)) partial_cascade(clk, cascade_pass);
    kv_macro_case #(.ROWS(65536)) full_reticle_bank(clk, full_pass);
    initial begin
        wait (single_pass && cascade_pass && full_pass);
        $display("KV_MACRO_VCS_PASS");
        $finish;
    end
    initial begin
        #100000;
        $fatal(1, "KV macro adapter test timeout");
    end
endmodule
