`timescale 1ns/1ps
module config_probe #(parameter int ROWS=4)(input logic clk,output bit done);
    bit rst,cfg,cmd;
    logic [15:0] addr;
    logic [127:0] word_in;
    wire ready,cmd_ready,busy,err,request;
    wire [ROWS-1:0] written;
    int observed;
    taalas_stories260k_top #(.MAC_ROWS(ROWS),.HEAD_BITS(10)) core(
        .clk(clk),.rst_n(rst),.cfg_valid_i(cfg),.cfg_space_i(3'd0),
        .cfg_addr_i(addr),.cfg_data_i(word_in),.cfg_ready_o(ready),
        .cmd_valid_i(cmd),.cmd_ready_o(cmd_ready),.prompt_len_i(10'd1),
        .answer_len_i(10'd1),.stop_eos_i(1'b0),.eos_id_i('0),
        .in_valid_i(1'b0),.token_i('0),.logit_ready_i(1'b0),.out_ready_i(1'b0),
        .busy_o(busy),.error_o(err),.in_ready_o(request));
    for(genvar r=0;r<ROWS;r++) begin : monitors
        assign written[r]=core.rows[r].weights.we;
        always @(posedge clk) if(written[r]) begin
            if(!rst || r!=ROWS-1 || core.rows[r].weights.addr!==16288/ROWS-1 ||
               core.rows[r].weights.din!==128'(observed+1))
                $fatal(1,"stale or misdirected local write");
            observed++;
        end
    end
    initial begin
        repeat(3) @(negedge clk);
        for(int age=0;age<4;age++) begin
            rst=1;cfg=1;addr=2144;word_in='1;
            @(negedge clk);cfg=0;
            repeat(age) @(negedge clk);
            rst=0;
            repeat(2) @(negedge clk);
            if(observed || |written) $fatal(1,"undrained pipeline after reset");
        end
        rst=1;cfg=1;cmd=1;
        for(int i=1;i<=32;i++) begin
            addr=16287;word_in=128'(i);
            @(negedge clk);
            if(cmd_ready || busy || !ready || err) $fatal(1,"configuration arbitration");
        end
        cfg=0;
        repeat(4) begin
            @(posedge clk);
            if(cmd_ready || busy) $fatal(1,"command passed pending write");
        end
        @(negedge clk);
        if(!cmd_ready || observed!=32) $fatal(1,"write drain");
        @(negedge clk);
        if(!busy || !request || ready || err) $fatal(1,"held command not accepted");
        cmd=0;done=1;
    end
endmodule
module test_config_window;
    bit clk;
    wire a,b;
    always #5 clk=~clk;
    config_probe #(1) single(clk,a);
    config_probe #(4) parallel_rows(clk,b);
    initial begin
        repeat(100) @(negedge clk);
        if(!a || !b) $fatal(1,"watchdog");
        $display("CONFIG_WINDOW_PASS rows=1,4 reset_points=4 repeated_writes=32");
        $finish;
    end
endmodule
