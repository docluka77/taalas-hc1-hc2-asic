// Run against the pinned IHP FUNCTIONAL vendor models and the raw bank.
module kv_sg13g2_case #(
    parameter int ROWS = 4097,
    localparam int ROW_W = (ROWS > 1) ? $clog2(ROWS) : 1
) (input logic clk, output bit passed);
    bit enable, write;
    logic [ROW_W-1:0] row;
    logic [71:0] data_i, data_o;
    logic [71:0] held;
    bit checked_read;
    int sampled_rows[$];
    int checked_words;

    taalas_kv_sram_bank_sg13g2 #(.ROWS(ROWS)) dut (
        .clk(clk), .enable_i(enable), .write_i(write), .row_i(row),
        .data_i(data_i), .data_o(data_o)
    );

    function automatic logic [71:0] word(int address);
        logic [63:0] payload;
        logic [7:0] check_bits;
        payload = 64'h9e37_79b9_7f4a_7c15 * 64'(address + 1);
        check_bits = 8'(address) ^ 8'(address >> 12) ^ 8'h7f;
        word = {check_bits, payload};
    endfunction

    task automatic request(bit en, bit we, int address, logic [71:0] data,
                           logic [71:0] expected);
        @(negedge clk);
        enable = en;
        write = we;
        row = ROW_W'(address);
        data_i = data;
        #1;
        if (checked_read && data_o !== held)
            $fatal(1, "row change altered previous read before capture: rows=%0d addr=%0d",
                   ROWS, address);
        @(posedge clk);
        #1;
        if (en && !we) begin
            if (data_o !== expected)
                $fatal(1, "packed data/ECC mismatch: rows=%0d addr=%0d got=%018h exp=%018h",
                       ROWS, address, data_o, expected);
            held = expected;
            checked_read = 1;
            checked_words++;
        end else if (checked_read && data_o !== held) begin
            $fatal(1, "inactive or write request changed previous read: rows=%0d addr=%0d",
                   ROWS, address);
        end
    endtask

    initial begin
        for (int base = 0; base < ROWS; base += 4096) begin
            int last_row;
            last_row = (base + 4096 < ROWS) ? base + 4095 : ROWS - 1;
            sampled_rows.push_back(base);
            if (last_row != base)
                sampled_rows.push_back(last_row);
        end

        // Writing both halves of packed ECC leaves each companion row's
        // check bits intact. Reads alternate between distant depth slices.
        foreach (sampled_rows[i])
            request(1, 1, sampled_rows[i], word(sampled_rows[i]), '0);
        foreach (sampled_rows[i]) begin
            int reverse;
            reverse = sampled_rows[sampled_rows.size() - i - 1];
            request(1, 0, sampled_rows[i], '0, word(sampled_rows[i]));
            request(1, 0, reverse, '0, word(reverse));
        end
        request(0, 1, 0, ~word(0), '0);
        request(1, 0, 0, '0, word(0));
        if (ROWS > 4096) begin
            request(1, 1, 0, ~word(0), '0);
            request(1, 0, 4096, '0, word(4096));
            request(1, 0, 0, '0, ~word(0));
            request(1, 1, 4096, ~word(4096), '0);
            request(1, 0, 0, '0, ~word(0));
            request(1, 0, 4096, '0, ~word(4096));
        end

        $display("KV_SG13G2_CASE rows=%0d checked_words=%0d", ROWS, checked_words);
        passed = 1;
    end
endmodule

module tb_kv_macro_sg13g2;
    bit clk;
    wire small_pass, half_pass, partial_pass, full_pass;
    always #5 clk = !clk;
    kv_sg13g2_case #(.ROWS(1)) u_single_row(clk, small_pass);
    kv_sg13g2_case #(.ROWS(4097)) u_packed_ecc(clk, half_pass);
    kv_sg13g2_case #(.ROWS(8193)) u_partial_cascade(clk, partial_pass);
    kv_sg13g2_case #(.ROWS(65536)) u_full_reticle_bank(clk, full_pass);
    initial begin
        wait (small_pass && half_pass && partial_pass && full_pass);
        $display("KV_SG13G2_VCS_PASS");
        $finish;
    end
    initial begin
        #100000;
        $fatal(1, "SG13G2 macro adapter test timeout");
    end
endmodule
