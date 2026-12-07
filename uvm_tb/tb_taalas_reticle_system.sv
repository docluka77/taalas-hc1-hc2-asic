`timescale 1ns/1ps
`include "uvm_macros.svh"
interface reticle_if(input logic clk);
 bit rst_n;bit [7:0] valid;logic [7:0] ready;bit [159:0] ids;bit [11:0] cooldown;
 logic sampled;logic [2:0] slot;logic [11:0] position;logic [95:0] launch_pos;
 logic [127:0] completed;logic [31:0] busy,done,perf;logic [19:0] token;
endinterface
package reticle_pkg;
 import uvm_pkg::*;
 class multiuser_test extends uvm_test;
  `uvm_component_utils(multiuser_test)
  virtual reticle_if v;
  function new(string name,uvm_component parent);super.new(name,parent);endfunction
  task run_phase(uvm_phase phase);
   int sent[8],seen[8],total,finished,limit,cyc;bit [7:0] accepted;
   bit [31:0] visited;int expected_slot[$];int next_slot;
   phase.raise_objection(this);
   if(!uvm_config_db#(virtual reticle_if)::get(this,"","vif",v) || !$value$plusargs("CD=%d",v.cooldown)) `uvm_fatal("CFG","vif or cooldown")
   limit=2;repeat(4) @(negedge v.clk);v.rst_n=1;
   while((finished<8*limit || v.valid!=0) && cyc<12000) begin
    for(int u=0;u<8;u++) begin v.valid[u]=sent[u]<limit;v.ids[20*u+:20]=20'(u*123+sent[u]*21+1);end
    @(posedge v.clk); accepted=v.valid&v.ready;
    if($isunknown(v.ready) || !$onehot0(accepted)) `uvm_fatal("ARB","multiple or unknown grant")
    for(int u=0;u<8;u++) if(accepted[u]) begin
     if(u!=total%8) `uvm_fatal("FAIRNESS",$sformatf("grant=%d ordinal=%d",u,total))
     sent[u]++;total++;expected_slot.push_back(u);
    end
    if($isunknown({v.busy,v.done,v.sampled})) `uvm_fatal("UNKNOWN","wavefront telemetry")
    visited|=v.done;
    if(v.sampled) begin
     if(!expected_slot.size()) `uvm_fatal("DUPLICATE","unsolicited completion")
     next_slot=expected_slot.pop_front();
     if(v.slot!==next_slot[2:0] || v.position!==12'(seen[next_slot]) || $isunknown(v.token))
      `uvm_fatal("RETIRE",$sformatf("expected slot/pos=%0d/%0d got=%0d/%0d token=%h",next_slot,seen[next_slot],v.slot,v.position,v.token))
     seen[next_slot]++;finished++;
    end
    @(negedge v.clk);cyc++;
   end
   if(finished!=16 || total!=16 || visited!==32'hffffffff) `uvm_fatal("WAVEFRONT",$sformatf("accepted=%d retired=%d tile_done=%h",total,finished,visited))
   repeat(4) begin @(posedge v.clk);if(v.sampled!==0) `uvm_fatal("DRAIN","duplicate completion") end
   foreach(seen[u]) if(v.launch_pos[12*u+:12]!==12'(limit) || v.completed[16*u+:16]!==16'(limit))
    `uvm_fatal("USER_COUNT",$sformatf("slot=%0d accepted=%d complete=%d",u,v.launch_pos[12*u+:12],v.completed[16*u+:16]))
   if(v.perf!==16) `uvm_fatal("PERF",$sformatf("retired=%d",v.perf))
   `uvm_info("NEW_UVM_PASS",$sformatf("cooldown=%0d accepted=%0d retired=%0d visited=%h cycles=%0d",v.cooldown,total,finished,visited,cyc),UVM_NONE)
   phase.drop_objection(this);
  endtask
 endclass
endpackage
module tb_reticle_system;
 import uvm_pkg::*;import reticle_pkg::*;bit clk;always #5 clk=~clk;reticle_if v(clk);
 taalas_hc1_32layer_reticle_top #(.LEGACY_EMBED8(1)) dut(.clk(clk),.rst_n(v.rst_n),
 .s_axi_awaddr('0),.s_axi_awvalid(1'b0),.s_axi_wdata('0),.s_axi_wstrb('0),.s_axi_wvalid(1'b0),.s_axi_bready(1'b1),
 .s_axi_araddr('0),.s_axi_arvalid(1'b0),.s_axi_rready(1'b1),
 .usr_cfg_we_i(1'b0),.usr_cfg_slot_i('0),.usr_cfg_lora_rank_i('0),.usr_cfg_lora_alpha_i('0),.usr_cfg_hc2_mode_i(1'b0),.usr_cfg_kv_clear_i(1'b0),
 .usr_req_valid_i(v.valid),.usr_req_ready_o(v.ready),.usr_req_tok_id_i(v.ids),.inter_token_cooldown_i(v.cooldown),
 .c2c_ext_en_i(1'b0),.c2c_tx_ready_i(1'b1),.c2c_rx_valid_i(1'b0),.c2c_rx_flit_i('0),.wavefront_tile_busy_o(v.busy),
 .wavefront_tile_done_o(v.done),.last_sampled_token_o(v.token),.token_sampled_pulse_o(v.sampled),.sampled_user_slot_o(v.slot),.sampled_user_tok_pos_o(v.position),
 .user_token_pos_flat_o(v.launch_pos),.user_completed_cnt_flat_o(v.completed),.perf_token_cnt_o(v.perf));
 initial begin uvm_config_db#(virtual reticle_if)::set(null,"*","vif",v);run_test();end
endmodule
