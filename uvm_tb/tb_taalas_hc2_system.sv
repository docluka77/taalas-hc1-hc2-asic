`timescale 1ns/1ps
`include "uvm_macros.svh"
interface hc2_if(input logic clk);
 bit rst_n, valid, diag, mla; bit [3:0] fault,user_id; bit [7:0] id,pos; bit [63:0] word;
 bit [31:0] act; bit [7:0] exponent; bit [3:0] req,we; bit [15:0] users; bit [31:0] positions;
 logic [3:0] moe,mac, result_valid;
 logic [3:0][1:0][31:0] fp_lane;
 logic [3:0][1:0][15:0] dot_lane;
 logic [3:0][1:0][9:0] exp_lane;
 logic [3:0][1:0] nan_lane;
 logic [3:0][7:0] moe_id,exponents;
 logic [3:0][31:0] activations,mac_activations;
 logic [3:0][3:0] kv_user;
 logic [3:0][7:0] kv_pos;
 logic ready,outvalid; logic [7:0] seqno; logic [63:0] outword; logic [3:0] grant,rv; logic [255:0] dout;
 logic [15:0] good,crc,replay,tx; logic [31:0] fp;
endinterface
package hc2_tests;
 import uvm_pkg::*;
 class hc2_test extends uvm_test;
  `uvm_component_utils(hc2_test)
  virtual hc2_if v; logic [63:0] gold[$];int sent,received,ticks;
  typedef struct packed {bit [7:0] id,position,exponent; bit [3:0] user_id; bit [31:0] act;} sent_token_t;
  sent_token_t history[$]; int issue_count[4];bit check_context,all_lanes; int results[4]; int flip_die, flip_lane; bit [255:0] exponent_seen;
  function new(string name,uvm_component parent);super.new(name,parent);endfunction
  function automatic int mag2(bit [2:0] code);
   case(code) 0:return 0;1:return 1;2:return 2;3:return 3;4:return 4;5:return 6;6:return 8;7:return 12;endcase
  endfunction
  function automatic bit [31:0] last_die_result(bit [31:0] act,int exponent);
   int total=0; shortreal answer;
   for(int k=0;k<8;k++) begin
    int mult=mag2(act[k*4+:3])*mag2(3'(k+4));
    total+=act[k*4+3] ? -mult : mult;
   end
   // Die 3 uses E8M0 weight scale 130. Divide by four for the two doubled E2M1 inputs.
   if(exponent==255) return 32'h7fc00000;
   answer=total*(2.0**(exponent-126));return $shortrealtobits(answer);
  endfunction
  task check_die(int die);
   sent_token_t item;
   if($isunknown(v.result_valid[die])) `uvm_fatal("VALID_X","MAC result valid unknown")
   if(!v.result_valid[die]) return;
   if(results[die]>=history.size()) `uvm_fatal("EXTRA_MAC","unsolicited output")
   item=history[results[die]];
   for(int lane=0;lane<2;lane++) begin
    int dot=0; int exponent=int'(item.exponent)+127+((die+lane)%8)-256;
    shortreal single_value;
    bit [31:0] fp;
    for(int k=0;k<8;k++) begin
     int w=mag2(3'(3*lane+k+die+1));
     int x=mag2(item.act[4*k+:3]);
     dot+=(item.act[4*k+3]?-x:x)*w;
    end
    single_value=dot*(2.0**exponent);
    fp=(item.exponent==255)?32'h7fc00000:$shortrealtobits(single_value);
    if(die==flip_die && lane==flip_lane && results[die]==0) fp[23]=~fp[23];
    if({v.fp_lane[die][lane],v.dot_lane[die][lane],v.exp_lane[die][lane],v.nan_lane[die][lane]}
       !=={fp,16'(dot),10'(exponent),(item.exponent==255)})
      `uvm_fatal("MAC_LANE",$sformatf("die=%0d lane=%0d token=%0d exp=%h/%h dot=%h/%h fp=%h/%h nan=%b",die,lane,results[die],10'(exponent),v.exp_lane[die][lane],16'(dot),v.dot_lane[die][lane],fp,v.fp_lane[die][lane],v.nan_lane[die][lane]))
   end
   if($test$plusargs("PAIRED")) $display("MAC%0d %0d %h %h %h %h",die,results[die],v.fp_lane[die],v.dot_lane[die],v.exp_lane[die],v.nan_lane[die]);
   results[die]++;
  endtask
  int first_accept, first_retire, last_retire;
  task tick();
   logic [63:0] expected;
   @(posedge v.clk);
   if(v.valid && v.ready && sent==0) first_accept=ticks;
   if(v.valid && v.ready) begin gold.push_back(v.word);history.push_back({v.id,v.pos,v.exponent,v.user_id,v.act});exponent_seen[v.exponent]=1;sent++;
    if($test$plusargs("PAIRED")) $display("ACCEPT %0d %h %h %h %h %h %h",sent-1,v.word,v.id,v.pos,v.user_id,v.act,v.exponent);
   end
   if(check_context) for(int die=0;die<4;die++) begin
    if($isunknown({v.moe[die],v.mac[die]}) || v.moe[die]!==v.mac[die]) `uvm_fatal("ISSUE","invalid issue")
    if(v.moe[die]) begin
     if(issue_count[die]>=history.size()) `uvm_fatal("EXTRA_ISSUE",$sformatf("die=%0d",die))
     if((v.moe_id[die]^8'(die))!==history[issue_count[die]].id || v.kv_user[die]!==history[issue_count[die]].user_id ||
        v.kv_pos[die]!==history[issue_count[die]].position || v.activations[die]!==history[issue_count[die]].act ||
        v.mac_activations[die]!==history[issue_count[die]].act || v.exponents[die]!==history[issue_count[die]].exponent)
      `uvm_fatal("DIE_CONTEXT",$sformatf("die=%0d issue=%0d",die,issue_count[die]))
     issue_count[die]++;
    end
   end
   if(all_lanes) for(int d=0;d<4;d++) check_die(d);
   if(v.outvalid===1) begin
    if(received==0) first_retire=ticks;
    last_retire=ticks;
    if(gold.size()==0) `uvm_fatal("DUPLICATE","unexpected cluster output")
    expected=gold.pop_front();
    if(v.outword!==expected || v.seqno!==received[7:0])
      `uvm_fatal("TOKEN_DATA",$sformatf("n=%0d expected=%h got=%h seq=%h",received,expected,v.outword,v.seqno))
    if((check_context || $test$plusargs("FP")) && v.fp!==last_die_result(history[received].act,history[received].exponent))
      `uvm_fatal("RESULT_FP32",$sformatf("token=%d expected=%h got=%h",received,last_die_result(history[received].act,history[received].exponent),v.fp))
    if($test$plusargs("PAIRED")) $display("RETIRE %0d %h %h %h",received,v.seqno,v.outword,v.fp);
    received++;
   end
   if(++ticks>12000) `uvm_fatal("DRAIN",$sformatf("%0d accepted %0d delivered",sent,received))
   @(negedge v.clk);
  endtask
  task submit(bit [63:0] data,int n);
   int start_count; start_count=sent;v.valid=1;v.word=data;v.id=n;v.user_id=4'(n+3);v.pos=n;v.act=$urandom;v.exponent=125+n%5;
   if(all_lanes) begin
    v.exponent=8'(n);
    if(n<16) v.act={8{4'(n)}};
   end
   do tick(); while(sent==start_count);
   v.valid=0;v.word=~data;v.pos=8'hb4;v.user_id=4'hd;v.id='1;v.act='1;v.exponent='1;
  endtask
  task run_phase(uvm_phase phase);
   string mode;int count;bit [63:0] data;
   phase.raise_objection(this);
   if(!uvm_config_db#(virtual hc2_if)::get(this,"","vif",v) || !$value$plusargs("MODE=%s",mode)) `uvm_fatal("CFG","vif/mode")
   repeat(4) @(negedge v.clk);v.rst_n=1;tick();
   all_lanes=(mode=="lanes" || $test$plusargs("ALL_LANES"));
   if(!$value$plusargs("CHECK_DIE=%d",flip_die)) flip_die=-1;
   if(!$value$plusargs("CHECK_LANE=%d",flip_lane)) flip_lane=-1;
   check_context=(all_lanes || mode=="issue" || mode=="fault" || mode=="fp");
   count=(mode=="smoke" || mode=="context")?1:288;
   for(int i=0;i<count;i++) begin
    if(mode=="fault" && i%27==0) begin v.fault=4'b0001;end
    data=i<64 ? (64'd1<<(i%64)) : i<128 ? ~(64'd1<<(i%64)) : {$urandom,$urandom};
    if(mode=="fp" && i%27==0) v.fault=4'b1000;
    submit(data,i);
    if(mode=="fp" && i%27==0) begin while(received<sent) tick();v.fault=0;end
    if(mode=="fault" && i%27==0) begin repeat(5) tick();v.fault=0;end
   end
   while(gold.size()) tick();repeat(12) tick();
   if(received!=count || v.good!==16'(4*count)) `uvm_fatal("LINK_COUNTS",$sformatf("received=%0d good=%d",received,v.good))
   if((mode=="fault" || mode=="fp") && (v.replay===0 || v.crc===0 || $isunknown({v.replay,v.crc}))) `uvm_fatal("REPLAY","no CRC/replay")
   if(check_context) foreach(issue_count[die])
    if(issue_count[die]!=count) `uvm_fatal("ISSUE_COUNT",$sformatf("die=%d count=%d expected=%d",die,issue_count[die],count))
   if(all_lanes && exponent_seen!=={256{1'b1}}) `uvm_fatal("EXP_COVERAGE","missing E8M0 encoding")
   if(all_lanes) foreach(results[d]) begin
    if(results[d]!=count) `uvm_fatal("MAC_COUNT","missing MAC result")
    for(int l=0;l<2;l++) `uvm_info("LANE_COUNT",$sformatf("die=%0d lane=%0d results=%0d",d,l,results[d]),UVM_LOW)
   end
   if(mode=="context") begin
    v.diag=1;v.req=1;v.users=16'd3;v.positions=0;#1;
    if(v.grant[0]!==1) `uvm_fatal("DIAG","grant")
    tick();
    if(v.rv[0]!==1 || v.dout[63:0]!==64'd1)
      `uvm_fatal("TOKEN_CONTEXT",$sformatf("accepted user=3 pos=0 data=1, KV returned %h",v.dout[63:0]))
   end
   $display("HC2_LINK_TIMING frames=%0d first_latency_cycles=%0d retirement_span_cycles=%0d",
            received,first_retire-first_accept,last_retire-first_retire);
   `uvm_info("NEW_UVM_PASS",$sformatf("mode=%s accepted=%0d delivered=%0d good=%0d crc=%0d replay=%0d",mode,sent,received,v.good,v.crc,v.replay),UVM_NONE)
   phase.drop_objection(this);
  endtask
 endclass
endpackage
module tb_hc2_system;
 import uvm_pkg::*;import hc2_tests::*;bit clk;always #5 clk=~clk;hc2_if v(clk);
 taalas_hc2_multichip_cluster_top dut(.clk(clk),.rst_n(v.rst_n),.mla_mode_en_i(v.mla),.topk_mode_i(1'b0),.shared_expert_en_i(1'b0),
 .cluster_tok_valid_i(v.valid),.cluster_tok_ready_o(v.ready),.cluster_tok_id_i(v.id),.cluster_user_id_i(v.user_id),
 .cluster_tok_pos_i(v.pos),.cluster_tok_latent_i(v.word),.cluster_act_mxfp4_i(v.act),.cluster_act_e8m0_i(v.exponent),.c2c_link_err_inj_i(v.fault),
 .sram_diag_en_i(v.diag),.sram_port_req_valid_i(v.req),.sram_port_req_we_i(v.we),.sram_port_user_id_i(v.users),.sram_port_token_pos_i(v.positions),
 .sram_port_head_sub_i('0),.sram_port_wdata_i('0),.sram_err_inj_en_i(1'b0),.sram_err_inj_port_i('0),.sram_err_inj_bit_i('0),.sram_err_inj_double_i(1'b0),
 .sram_port_grant_o(v.grant),.sram_port_resp_valid_o(v.rv),.sram_port_resp_rdata_o(v.dout),.cluster_out_valid_o(v.outvalid),
 .cluster_out_flit_o(v.outword),.cluster_out_seq_o(v.seqno),.cluster_out_fp32_o(v.fp),.cluster_rx_good_o(v.good),.cluster_crc_errors_o(v.crc),.cluster_llr_replays_o(v.replay),.cluster_tx_frames_o(v.tx));
 for(genvar d=0;d<4;d++) begin
  assign v.result_valid[d]=dut.die_mac_valid[d];
  assign v.dot_lane[d]=dut.die_mac_dot16[d];
  assign v.exp_lane[d]=dut.die_mac_exp10[d];
  assign v.fp_lane[d]=dut.die_mac_fp32[d];
  assign v.nan_lane[d]=dut.gen_hc2_dies[d].u_mxfp4_mac.nan_flag_o;
  assign v.moe[d]=dut.gen_hc2_dies[d].u_moe_router.valid_i;
  assign v.mac[d]=dut.gen_hc2_dies[d].u_mxfp4_mac.valid_i;
  assign v.moe_id[d]=dut.gen_hc2_dies[d].u_moe_router.token_id_i;
  assign v.activations[d]=dut.gen_hc2_dies[d].u_moe_router.act_mxfp4_i;
  assign v.mac_activations[d]=dut.gen_hc2_dies[d].u_mxfp4_mac.act_mxfp4_i;
  assign v.exponents[d]=dut.gen_hc2_dies[d].u_mxfp4_mac.act_e8m0_i;
  assign v.kv_user[d]=dut.gen_hc2_dies[d].u_disagg_sram.port_user_id_i[3:0];
  assign v.kv_pos[d]=dut.gen_hc2_dies[d].u_disagg_sram.port_token_pos_i[7:0];
 end
 initial begin uvm_config_db#(virtual hc2_if)::set(null,"*","vif",v);run_test();end
endmodule
