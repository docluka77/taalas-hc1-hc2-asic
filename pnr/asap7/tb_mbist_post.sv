`timescale 1ns/100fs
// External synchronous SRAM model and independent March C- pin trace.
module tb_mbist_post;
    logic clk_i=0, rst_n_i=0, start_i=0, checkerboard_i=0;
    logic [11:0] max_addr_i=15;
    logic [63:0] sram_dout_flat_i=0;
    wire bist_en_o, bist_wen_o, bist_ren_o, running_o, done_o, pass_o, fail_o;
    wire [3:0] bist_men_o, fail_bank_o;
    wire [11:0] bist_addr_o, fail_addr_o;
    wire [15:0] bist_din_o, bist_bm_o, fail_exp_o, fail_obs_o;
    wire [2:0] fail_stage_o;
    wire [8:0] fail_cnt_o;
    taalas_sram_mbist_ctrl dut (.*);
    logic [15:0] mem [0:3][0:15];
    int reads=0, writes=0, masks=0, injected=0;
    real half_period=0.300;
    string vcd;
    initial begin
        void'($value$plusargs("HALF_NS=%f",half_period));
        forever #(half_period) clk_i=~clk_i;
    end
    initial begin
        repeat (4000) @(posedge clk_i);
        $fatal(1,"MBIST_TIMEOUT");
    end
    task automatic op(input int b, a, input bit rd, input logic [15:0] data, mask,
                      input bit flip);
        logic [15:0] value;
        @(posedge clk_i);
        if ({running_o,done_o,bist_en_o,bist_men_o,bist_ren_o,bist_wen_o,bist_addr_o}
            !== {3'b101,4'b0001 << b,rd,!rd,a[11:0]})
            $fatal(1,"MBIST_BUS bank=%0d addr=%0d rd=%b time=%t",b,a,rd,$time);
        if (rd) begin
            if (mem[b][a] !== data) $fatal(1,"MBIST_READ_DATA");
            value=mem[b][a] ^ (flip ? 16'h0001 : 16'h0000);
            if (flip) injected++;
            sram_dout_flat_i[16*b+:16] <= #(half_period) value;
            reads++;
        end else begin
            if (bist_din_o !== data || bist_bm_o !== mask) $fatal(1,"MBIST_WRITE_DATA");
            mem[b][a]=(mem[b][a] & ~bist_bm_o) | (bist_din_o & bist_bm_o);
            if (mask!=16'hffff) masks++;
            writes++;
        end
    endtask
    task automatic idle_compare;
        @(posedge clk_i);
        if ({running_o,bist_en_o,bist_men_o,bist_wen_o,bist_ren_o} !== 8'hc0)
            $fatal(1,"MBIST_COMPARE_CONTROL");
    endtask
    function automatic logic [15:0] pattern(input bit cb, input int a);
        return cb ? (a[0] ? 16'haaaa : 16'h5555) : 16'h0;
    endfunction
    task automatic march(input bit cb, fault);
        int a;
        logic [15:0] bg;
        @(negedge clk_i);
        start_i=1; checkerboard_i=cb;
        @(negedge clk_i); start_i=0;
        for (int b=0;b<4;b++) begin
            for (int j=0;j<16;j++) op(b,j,0,pattern(cb,j),16'hffff,0);
            for (int m=1;m<=5;m++) begin
                for (int j=0;j<16;j++) begin
                    a=m<=2 ? j : 15-j;
                    bg=m[0] ? pattern(cb,a) : ~pattern(cb,a);
                    op(b,a,1,bg,0,fault && b==2 && a==3 && m==1);
                    if (m==5) idle_compare();
                    else op(b,a,0,~bg,16'hffff,0);
                end
            end
            op(b,0,0,16'hffff,16'hffff,0);
            op(b,0,0,16'h0000,16'h00ff,0);
            op(b,0,1,16'hff00,0,0);
            idle_compare();
        end
        @(posedge clk_i);
        if ({running_o,done_o,pass_o,fail_o,fail_cnt_o} !== {2'b01,!fault,fault,8'b0,fault})
            $fatal(1,"MBIST_STATUS cb=%b injection=%b",cb,fault);
        if (fault && {fail_stage_o,fail_bank_o,fail_addr_o,fail_exp_o,fail_obs_o}
                     !== {3'd1,4'd2,12'd3,16'h0000,16'h0001}) $fatal(1,"MBIST_SIGNATURE");
        $display("MBIST_CASE cb=%b injected=%b stage=%d count=%d",cb,fault,fail_stage_o,fail_cnt_o);
    endtask
    initial begin
        // Negative control, a separate run. Sweep reset release over the
        // entire period to prove the annotated monitor fires on the real pins.
        if ($test$plusargs("REMOVAL_PROBE")) begin
            $display("PROBE_RESET_BEGIN");
            for (int ps=0;ps<600;ps+=2) begin
                repeat (3) @(negedge clk_i);
                #(ps * 0.001) rst_n_i=1;
                repeat (2) @(negedge clk_i);
                rst_n_i=0;
            end
            $fatal(1,"MISSING_RESET_CHECK");
        end
        repeat (6) @(negedge clk_i);
        rst_n_i=1;
        repeat (2) @(negedge clk_i);
        if ($value$plusargs("VCD=%s",vcd)) begin
            $dumpfile(vcd);
            $dumpvars(1,dut);
        end
        $display("POST_ACTIVE_BEGIN");
        march(0,0);
        march(1,0);
        march(0,1);
        if (reads!=972 || writes!=984 || masks!=12 || injected!=1) $fatal(1,"MBIST_COUNTS");
        @(negedge clk_i);
        $display("MBIST_POST_PASS banks=4 depth=16 reads=972 writes=984 masks=12 injected=1");
        $finish;
    end
endmodule
