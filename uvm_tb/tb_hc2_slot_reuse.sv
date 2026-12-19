module tb_hc2_slot_reuse;
  bit clk, rst_n, valid, wr, mla, inject;
  bit [15:0] clear;
  bit [3:0] user_id, head;
  bit [7:0] pos;
  bit [63:0] din;
  wire [63:0] dout;
  wire grant, rv, sec, ded;
  always #5 clk=!clk;
  taalas_hc2_disagg_sram_fabric #(.NUM_PORTS(1),.BANK_DEPTH(256)) dut(
    .clk(clk),.rst_n(rst_n),.mla_mode_en_i(mla),.ret_sleep_i(1'b0),
    .user_slot_clear_i(clear),.port_req_valid_i(valid),.port_req_we_i(wr),
    .port_user_id_i(user_id),.port_token_pos_i(pos),.port_head_sub_i(head),
    .port_wdata_i(din),.port_grant_o(grant),.port_resp_valid_o(rv),
    .port_resp_rdata_o(dout),.err_inj_en_i(inject),.err_inj_port_i(2'd0),
    .err_inj_bit_i(6'd0),.err_inj_double_i(1'b1),.port_sec_err_o(sec),.port_ded_err_o(ded));
  task automatic access_word(input bit write_op, input bit [3:0] uid, h, input bit [7:0] p, input bit [63:0] value);
    valid=1;wr=write_op;user_id=uid;pos=p;head=h;din=value;
    #1; if (grant!==1) $fatal(1,"not accepted");
    @(negedge clk); valid=0;
    if(!write_op && (rv!==1 || dout!==value || sec!==0 || ded!==0))
      $fatal(1,"uid=%0d pos=%0d head=%0d got=%h want=%h sec=%b ded=%b",uid,p,h,dout,value,sec,ded);
  endtask
  initial begin
    repeat(2) @(negedge clk);rst_n=1;mla=1;
    if($test$plusargs("GQA")) begin
      mla=0;
      for(int p=0;p<32;p++) for(int h=0;h<8;h++) access_word(1,2,h,p,1+8*p+h);
      for(int p=0;p<32;p++) for(int h=0;h<8;h++) access_word(0,2,h,p,1+8*p+h);
      // The next token evicts an older word. The old logical address
      // must miss, never exposing a different token or an MLA payload.
      access_word(1,2,0,32,64'h6001);
      access_word(0,2,6,0,0);
      access_word(0,2,0,32,64'h6001);
      access_word(0,2,7,0,8);
      mla=1;
      access_word(0,2,0,0,0);
      access_word(1,2,0,0,64'h7abc);
      mla=0;
      access_word(0,2,0,0,0);
    end else begin
      access_word(1,2,0,247,64'h1234);
      access_word(1,3,0,247,64'h5678);
      if($test$plusargs("WRAP")) begin
        repeat(65535) begin clear=4;@(negedge clk);clear=0;@(negedge clk);end
        access_word(0,3,0,247,64'h5678);
      end else begin
        rst_n=0;repeat(2) @(negedge clk);rst_n=1;
      end
      access_word(0,2,0,247,0);
      inject=1;access_word(0,2,0,247,0);inject=0;
      access_word(1,2,0,247,64'habcd);
      access_word(0,2,0,247,64'habcd);
    end
    $display("HC2_REUSE_PASS");$finish;
  end
endmodule
