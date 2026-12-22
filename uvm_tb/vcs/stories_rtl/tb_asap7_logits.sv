`timescale 1ns/100fs
// Same pin-level scoreboard for the INT10 RTL and a functional mapped netlist.
// This test never drives a continuation ID or a reference logit into the DUT.
module tb_asap7_logits;
    logic clk = 0, rst_n = 0;
`ifdef TAALAS_POST_ROUTE
    always #1.250 clk = ~clk; // 2500 ps in stories.sdc
`else
    always #5 clk = ~clk;
`endif
    logic cfg_valid_i = 0, cfg_ready_o;
    logic [2:0] cfg_space_i = 0;
    logic [15:0] cfg_addr_i = 0;
    logic [127:0] cfg_data_i = 0;
    logic cmd_valid_i = 0, cmd_ready_o;
    logic [9:0] prompt_len_i = 1, answer_len_i = 8;
    logic stop_eos_i = 0;
    logic [8:0] eos_id_i = 2;
    logic in_valid_i = 0, in_ready_o;
    logic [19:0] token_i = 1;
    logic logit_valid_o, logit_ready_i = 1;
    logic [8:0] logit_id_o, token_o, pos_o;
    logic signed [31:0] logit_o;
    logic out_valid_o, out_ready_i = 1, answer_o, last_o, error_o, busy_o;
`ifdef TAALAS_MAPPED
    taalas_stories260k_top dut (.*);
`else
    taalas_stories260k_top #(.MAC_ROWS(4), .HEAD_BITS(10)) dut (.*);
`endif
    int tokens = 0, logits = 0, stalled = 0, hold_cycles = 0;
    int tok_ref[0:7];
    logic signed [31:0] score_ref[0:4095];
    string img, tok, scores;
    bit check_outputs = 0;
`ifdef TAALAS_POST_ROUTE
    // Capture 64 cycles after accepting the prompt. Compare all 4096 logits.
    string capture;
    initial begin
        wait (check_outputs);
        $display("POST_ACTIVE_BEGIN");
        wait (in_valid_i);
        do @(posedge clk); while (in_ready_o !== 1);
        if ($value$plusargs("VCD=%s",capture)) begin
            @(negedge clk);
            $dumpfile(capture);
            $dumpvars(1,dut);
            repeat (64) @(negedge clk);
            $dumpoff;
        end
    end
`endif

    // Keep every row of the first answer blocked for 17 full cycles.
    // Compare the value on each blocked cycle and the accepted cycle.
    always @(negedge clk) begin
        logit_ready_i = 1;
        if (check_outputs && tokens == 0 && logit_valid_o && hold_cycles < 17) begin
            logit_ready_i = 0;
            hold_cycles++;
        end else hold_cycles = 0;
    end

    always @(posedge clk) if (rst_n && check_outputs) begin
        if (error_o !== 0 || $isunknown({logit_valid_o,out_valid_o}))
            $fatal(1, "Error flag or unknown valid at %t", $time);
        if (!logit_ready_i && !logit_valid_o)
            $fatal(1, "Dropped stalled response");
        if (logit_valid_o) begin
            if (logits >= 4096 || logits/512 != tokens ||
                logit_id_o !== logits[8:0] || logit_o !== score_ref[logits])
                $fatal(1, "Logit mismatch index=%0d id=%0d got=%0d expected=%0d",
                       logits, logit_id_o, logit_o, score_ref[logits]);
            if (logit_ready_i) logits++;
            else stalled++;
        end
        if (out_valid_o && out_ready_i) begin
            if (tokens >= 8 || logits != (tokens+1)*512 || pos_o !== tokens[8:0] ||
                token_o !== tok_ref[tokens][8:0] || answer_o !== 1 || last_o !== (tokens==7))
                $fatal(1, "Token or metadata mismatch at %0d", tokens);
            tokens++;
        end
    end

    initial begin
        repeat (1000000) @(posedge clk);
        $fatal(1, "Timeout tokens=%0d logits=%0d", tokens, logits);
    end

    initial begin
        int f, bank, addr, t;
        logic [127:0] word;
        if (!$value$plusargs("IMG=%s",img) || !$value$plusargs("TOK=%s",tok) ||
            !$value$plusargs("SCORES=%s",scores)) $fatal(1,"Missing vectors");
        f=$fopen(tok,"r");
        if (!f) $fatal(1,"Token file missing");
        for (int i=0;i<8;i++) begin
            if ($fscanf(f,"%d",t)!=1 || t<0 || t>=512) $fatal(1,"Bad token %0d",i);
            tok_ref[i]=t;
        end
        $fclose(f);
        f=$fopen(scores,"r");
        if (!f) $fatal(1,"Score file missing");
        for (int i=0;i<4096;i++)
            if ($fscanf(f,"%d",score_ref[i])!=1 || $isunknown(score_ref[i]))
                $fatal(1,"Bad score %0d",i);
        $fclose(f);
        repeat (5) @(negedge clk);
        rst_n=1;
        f=$fopen(img,"r");
        if (!f) $fatal(1,"Model missing");
        for (int i=0;i<58905;i++) begin
            if ($fscanf(f,"%d %d %h",bank,addr,word)!=3 || $isunknown(word))
                $fatal(1,"Bad model word %0d",i);
            @(negedge clk);
            cfg_valid_i=1; cfg_space_i=bank[2:0]; cfg_addr_i=addr[15:0]; cfg_data_i=word;
            do @(posedge clk); while (cfg_ready_o !== 1);
        end
        $fclose(f);
        @(negedge clk); cfg_valid_i=0; check_outputs=1; cmd_valid_i=1;
        do @(posedge clk); while (cmd_ready_o !== 1);
        @(negedge clk); cmd_valid_i=0; in_valid_i=1;
        do @(posedge clk); while (in_ready_o !== 1);
        @(negedge clk); in_valid_i=0;
        wait (tokens==8);
        repeat (5) @(negedge clk);
        if (busy_o !== 0 || logits!=4096 || stalled!=8704) $fatal(1,"Incomplete trace");
        $display("ASAP7_LOGITS_PASS words=58905 tokens=%0d logits=%0d blocked_cycles=%0d",tokens,logits,stalled);
        $finish;
    end
endmodule
