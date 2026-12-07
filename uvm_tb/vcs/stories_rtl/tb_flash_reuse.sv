// Compare the reused divider with the original streaming divider. Both
// consume exactly the same accepted beats and must finish on the same edge.
`timescale 1ns/1ps
module tb_flash_reuse;
    bit clk,rst_n,valid,last;
    logic [255:0] q;
    logic [127:0] k,v;
    wire [1:0] done;
    wire [255:0] result[2];
    wire [31:0] peak[2];
    wire [47:0] denom[2];
    int checked,beats;
    always #5 clk=~clk;
    for (genvar i=0;i<2;i++) begin : engines
        taalas_flash_decode_attention #(.HEAD_DIM(8),.GQA_RATIO(2),
            .PIPELINE_SCORE(1),.SINGLE_SEQUENCE(i==1)) dut(
            .clk(clk),.rst_n(rst_n),.start_seq_i(1'b0),.kv_valid_i(valid),
            .kv_last_i(last),.q_heads_i(q),.k_shared_i(k),.v_shared_i(v),
            .scale_log2e_q8_8_i(16'd131),.log2e_scale_en_i(1'b0),
            .step_valid_o(),.out_valid_o(done[i]),.attn_out_o(result[i]),
            .max_score_o(peak[i]),.denom_sum_o(denom[i]));
    end
    always @(posedge clk) if (rst_n) begin
        if ($isunknown(done) || done[0]!=done[1]) $fatal(1,"completion cycle");
        if (valid) beats++;
        if (done[0]) begin
            if ($isunknown({result[0],peak[0],denom[0]}) ||
                {result[0],peak[0],denom[0]}!=={result[1],peak[1],denom[1]})
                $fatal(1,"result mismatch at sequence %0d",checked);
            checked++;
        end
    end
    task automatic run_seq(int n,mode,abort_at);
        int prior;
        prior=checked;
        for (int j=0;j<8;j++) q[32*j+:32]=$urandom;
        if (mode==1 || mode==2) q='0; // equal scores and signed half ties
        for (int p=0;p<n;p++) begin
            repeat ($urandom_range(2,0)) begin valid=0; last=0; @(negedge clk); end
            valid=1; last=p==n-1;
            for (int j=0;j<4;j++) begin
                k[32*j+:32]=$urandom;
                v[32*j+:32]=$urandom;
            end
            if (mode==1) v={8{p[0] ? 16'h7fff : 16'h8000}};
            if (mode==2) v={8{p[0] ? 16'hffff : 16'h0000}};
            if (mode==3) k={8{16'(p*31)}};
            @(negedge clk);
        end
        valid=0; last=0;
        if (abort_at>=0) begin
            repeat (abort_at) @(negedge clk);
            rst_n=0; repeat (2) @(negedge clk); rst_n=1;
            repeat (16) @(negedge clk);
            if (checked!=prior) $fatal(1,"retired aborted sequence");
        end else begin
            repeat (15) @(negedge clk);
            if (checked!=prior+1) $fatal(1,"missing or repeated result");
        end
    endtask
    initial begin
        repeat (3) @(negedge clk); rst_n=1;
        for (int i=0;i<10;i++) run_seq(5,0,i);
        for (int i=0;i<4;i++) begin
            run_seq(1,i,-1); run_seq(2,i,-1); run_seq(511,i,-1); run_seq(512,i,-1);
        end
        repeat (112) run_seq($urandom_range(512,1),0,-1);
        if (checked!=128) $fatal(1,"coverage");
        $display("FLASH_REUSE_PASS sequences=%0d lanes=%0d beats=%0d resets=10",checked,16*checked,beats);
        $finish;
    end
endmodule
