// Cycle-sampled switching for the inference window of the unmodified
// Stories260K UVM driver. Count only adjacent known samples as transitions.
module stories_activity #(parameter int N=1)
  (input wire clock, input wire [N-1:0] state);
    longint unsigned ones[N], known[N], flips[N], adjacent[N];
    longint unsigned cycles=0, run=0;
    logic [N-1:0] old;
    function automatic void flush_run();
        if (run) for (int i=0;i<N;i++) begin
            if (!$isunknown(old[i])) begin
                known[i]+=run;
                adjacent[i]+=run-1;
                if (old[i]) ones[i]+=run;
            end
        end
    endfunction
    always @(posedge clock) if (tb_stories.capture) begin
        if (run==0) old=state;
        if (old!==state) begin
            flush_run();
            for (int i=0;i<N;i++) if (!$isunknown({old[i],state[i]})) begin
                adjacent[i]++;
                if (old[i]!=state[i]) flips[i]++;
            end
            old=state;
            run=0;
        end
        cycles++;
        run++;
    end
    final begin
        flush_run();
        for (int i=0;i<N;i++)
            $display("POWER_SAMPLE %m %0d %0d %0d %0d %0d %0d",i,cycles,known[i],ones[i],adjacent[i],flips[i]);
    end
endmodule

bind RM_IHPSG13_1P_4096x16_c3_bm_bist stories_activity #(.N(47)) narrow_activity(
    A_CLK, {A_DOUT,A_DIN,A_ADDR,A_REN,A_WEN,A_MEN});
bind RM_IHPSG13_1P_8192x32_c4 stories_activity #(.N(80)) wide_activity(
    A_CLK, {A_DOUT,A_DIN,A_ADDR,A_REN,A_WEN,A_MEN});
bind tb_stories stories_activity #(.N(203)) host_activity(
    clk,{cfg_data_i,cfg_addr_i,cfg_space_i,cfg_valid_i,token_i,in_valid_i,
         eos_id_i,stop_eos_i,answer_len_i,prompt_len_i,cmd_valid_i,out_ready_i,logit_ready_i,rst_n});

