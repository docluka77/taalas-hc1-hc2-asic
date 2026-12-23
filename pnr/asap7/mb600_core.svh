    // Dedicated 4x16, 12-bit-address implementation. One hot March states,
    // one operation per cycle, with read context available at compare time.
    if (NUM_BANKS != 4 || DATA_W != 16 || ADDR_W != 12) begin : unsupported_geometry
        initial $fatal(1, "mb600 requires four 16-bit banks with 12-bit addresses");
    end
    logic [15:0] phase;
    logic [3:0] banks;
    logic [11:0] addr, last;
    logic parity;
    logic [8:0] successor;
    logic cb, done, failed_sticky, pending, at_top;
    logic [1:0] carry;
    logic [2:0] hit_next;
    wire end_m0 = &hit_next;
    logic [2:0] zero_group;
    wire at_zero = &zero_group;
    wire failed = failed_sticky | pending;
    wire [8:0] visible_count;
    logic [2:0] stage, sig_stage;
    logic [BANK_W-1:0] sig_bank;
    logic [11:0] sig_addr;
    logic [15:0] sig_exp, sig_obs;
    logic [8:0] count;
    logic [3:0] expected;
    wire [1:0] bank = {banks[3]|banks[2],banks[3]|banks[1]};
    wire start = phase[0] && start_i;
    wire final_bank = phase[15] && banks[3];
    wire [1:0] base = {cb & parity,cb & ~parity};
    wire [1:0] read_pair = base ^ {2{phase[4] | phase[8]}};
    wire [15:0] exp_word = {{4{expected[3:2]}},{4{expected[1:0]}}};
    wire [15:0] observed = ({16{banks[0]}} & sram_dout_flat_i[15:0])
                         | ({16{banks[1]}} & sram_dout_flat_i[31:16])
                         | ({16{banks[2]}} & sram_dout_flat_i[47:32])
                         | ({16{banks[3]}} & sram_dout_flat_i[63:48]);
    wire compare = phase[3]|phase[5]|phase[7]|phase[9]|phase[11]|phase[15];
    wire miss = compare && (observed != exp_word);
    wire top = (addr == last);
    wire up = (phase[1] && !end_m0) || ((phase[3]||phase[5]) && !at_top);
    wire down = (phase[7]||phase[9]||phase[11]) && !at_zero;
    wire reload = ((phase[7]||phase[9]) && at_zero) || (phase[5] && at_top);
    wire hold_addr = !(start || phase[1] || compare);
    wire [11:0] inc = {addr[11:8] + {3'b0,carry[1]},
                       addr[7:4] + {3'b0,carry[0]}, addr[3:0] + 4'd1};
    logic [11:0] dec_group;
    wire [11:0] dec = {(&zero_group[1:0]) ? dec_group[11:8] : addr[11:8],
                        zero_group[0] ? dec_group[7:4] : addr[7:4], dec_group[3:0]};
    wire [8:0] incr_count = count + 1'b1;
    assign visible_count = pending ? successor : count;
    wire [1:0] write_pair = phase[12] ? 2'b11 : phase[13] ? 2'b00 :
                            (base ^ {2{phase[3]|phase[7]}});
    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            phase <= 16'b1;
            banks <= 4'b1;
            addr <= 0;
            last <= '1;
            cb <= 0;
            done <= 0;
            at_top <= 0;
            zero_group <= 0;
            carry <= 0;
            hit_next <= 0;
            expected <= 0;
            stage <= 0;
            parity <= 0;
            successor <= 0;
            dec_group <= 0;
            failed_sticky <= 0;
            pending <= 0;
            count <= 0;
            sig_exp <= 0;
            sig_obs <= 0;
            sig_bank <= 0;
            sig_addr <= 0;
            sig_stage <= 0;
        end else begin
            phase[0] <= (phase[0] && !start_i) || final_bank;
            phase[1] <= start || (phase[1] && !end_m0) || (phase[15] && !banks[3]);
            phase[2] <= (phase[1] && end_m0) || (phase[3] && !at_top);
            phase[3] <= phase[2];
            phase[4] <= (phase[3] && at_top) || (phase[5] && !at_top);
            phase[5] <= phase[4];
            phase[6] <= (phase[5] && at_top) || (phase[7] && !at_zero);
            phase[7] <= phase[6];
            phase[8] <= (phase[7] && at_zero) || (phase[9] && !at_zero);
            phase[9] <= phase[8];
            phase[10] <= (phase[9] && at_zero) || (phase[11] && !at_zero);
            phase[11] <= phase[10];
            phase[12] <= phase[11] && at_zero;
            phase[15:13] <= phase[14:12];
            if (start) begin
                last <= (max_addr_i == 0) ? '1 : max_addr_i;
                cb <= checkerboard_i;
                banks <= 1;
            end else if (phase[15] && !banks[3]) banks <= banks << 1;
            addr <= ({12{up}} & inc) | ({12{down}} & dec)
                  | ({12{reload}} & last) | ({12{hold_addr}} & addr);
            at_top <= top;
            // M0 advances each clock. M1 and M2 consume the carry saved
            // at the preceding read. Downward sweeps use parallel nibbles.
            carry[0] <= (phase[1] && addr[3:0] == 4'he) ||
                        ((phase[2] || phase[4]) && &addr[3:0]);
            carry[1] <= (phase[1] && addr[7:0] == 8'hfe) ||
                        ((phase[2] || phase[4]) && &addr[7:0]);
            for (int k=0; k<3; k++) begin
                hit_next[k] <= phase[1] && (inc[4*k +: 4] == last[4*k +: 4]);
                zero_group[k] <= addr[4*k +: 4] == 0;
                dec_group[4*k +: 4] <= addr[4*k +: 4] - 4'd1;
            end
            expected <= phase[14] ? 4'b1100 : {2{read_pair}};
            stage <= {phase[8]|phase[10]|phase[14],phase[4]|phase[6]|phase[14],
                      phase[2]|phase[6]|phase[10]};
            done <= final_bank || (done && !start);
            parity <= (up | down) ? ~parity : (hold_addr & parity) | (reload & last[0]);
            // Compares are separated by at least one non-compare cycle.
            successor <= (&count) ? count : incr_count;
            failed_sticky <= !start && failed;
            pending <= miss;
            count <= start ? 0 : visible_count;
            // Freeze the first erroneous sample. Mask all speculative values
            // until 'failed' is set, so the external signature never changes early.
            if (!failed && compare) begin
                sig_addr <= addr;
                sig_bank <= bank;
                sig_exp <= exp_word;
                sig_obs <= observed;
                sig_stage <= stage;
            end
        end
    end
    assign running_o = !phase[0];
    assign bist_en_o = running_o;
    assign bist_ren_o = phase[2]|phase[4]|phase[6]|phase[8]|phase[10]|phase[14];
    assign bist_wen_o = phase[1]|phase[3]|phase[5]|phase[7]|phase[9]|phase[12]|phase[13];
    assign bist_men_o = banks & {4{!(phase[0]|phase[11]|phase[15])}};
    assign bist_addr_o = addr;
    assign bist_din_o = {8{write_pair}};
    assign bist_bm_o = {{8{!phase[13]}},8'hff};
    assign done_o = done;
    assign pass_o = done && !failed;
    assign fail_o = failed;
    assign fail_stage_o = failed ? sig_stage : 0;
    assign fail_bank_o = failed ? {2'b0,sig_bank} : 0;
    assign fail_addr_o = failed ? sig_addr : 0;
    assign fail_exp_o = failed ? sig_exp : 0;
    assign fail_obs_o = failed ? sig_obs : 0;
    assign fail_cnt_o = visible_count;
endmodule
