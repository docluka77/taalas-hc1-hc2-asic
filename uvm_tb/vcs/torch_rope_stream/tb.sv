`timescale 1ns/1ps
`include "uvm_macros.svh"
interface operator_if(input logic clk);
  import uvm_pkg::*;
  logic rst,valid,key,bypass,out_valid,out_key,identity;
  logic [5:0] head,out_head; logic [2:0] chunk,out_chunk;
  logic [16:0] pos; logic [255:0] x,y;
  task automatic exercise();
    logic vi,ki,bi; logic [5:0] hi; logic [2:0] ci; logic [16:0] pi; logic [255:0] xi;
    string path; int fd,n,read,got,want,limit,transactions;
    logic ev,ek,ei; logic[5:0] eh; logic [2:0] ec; logic [255:0] ey,tol;
    if(!$value$plusargs("VECTORS=%s",path)) `uvm_fatal("VECTOR","missing filename")
    fd=$fopen(path,"r"); if(!fd) `uvm_fatal("VECTOR","open failed")
    rst=0; valid=0; repeat(3) @(negedge clk); rst=1;
    while(!$feof(fd)) begin
      read=$fscanf(fd,"%h %h %h %h %h %h %h %h %h %h %h %h %h %h",vi,ki,hi,ci,pi,bi,xi,ev,ek,eh,ec,ei,ey,tol);
      if(read<1 && $feof(fd)) break;
      if(read!=14) `uvm_fatal("VECTOR","truncated vector")
      {valid,key,head,chunk,pos,bypass,x}={vi,ki,hi,ci,pi,bi,xi};
      @(negedge clk);
      if(out_valid!==ev) `uvm_fatal("ROPE_VALID",$sformatf("cycle=%0d got=%b want=%b",n,out_valid,ev))
      if(ev) begin
        if({out_key,out_head,out_chunk,identity}!=={ek,eh,ec,ei}) `uvm_fatal("ROPE_TAG","misaligned tags")
        for(int i=0;i<16;i++) begin
          got=$signed(y[i*16+:16]); want=$signed(ey[i*16+:16]); limit=tol[i*16+:16];
          if($isunknown(y[i*16+:16]) || got<want-limit || got>want+limit)
            `uvm_fatal("ROPE_LANE",$sformatf("cycle=%0d lane=%0d got=%0d want=%0d tol=%0d",n,i,got,want,limit))
        end
        transactions++;
      end
      n++;
    end
    if(transactions!=112) `uvm_fatal("ROPE_COUNT","missing transactions")
    `uvm_info("NEW_UVM_PASS",$sformatf("transactions=%0d",transactions),UVM_LOW)
  endtask
endinterface

module tb_torch_rope_stream;
  import uvm_pkg::*;
  bit clk;
  always #5 clk = ~clk;
  operator_if bus(clk);
  taalas_rope_cordic_unit dut(.clk(clk),.rst_n(bus.rst),.valid_i(bus.valid),.is_key_i(bus.key),.head_id_i(bus.head),.pair_chunk_idx_i(bus.chunk),.token_pos_i(bus.pos),.ntk_scale_en_i(1'b0),.bypass_en_i(bus.bypass),.llama31_scale_mode_i(2'b0),.vec_in_i(bus.x),.valid_o(bus.out_valid),.is_key_o(bus.out_key),.head_id_o(bus.out_head),.pair_chunk_idx_o(bus.out_chunk),.vec_out_o(bus.y),.zero_pos_identity_o(bus.identity));

  class torch_rope_stream_test extends uvm_test;
    `uvm_component_utils(torch_rope_stream_test)
    virtual operator_if vif;
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    task run_phase(uvm_phase phase);
      phase.raise_objection(this);
      if (!uvm_config_db#(virtual operator_if)::get(this, "", "bus", vif))
        `uvm_fatal("CONFIG", "operator interface missing")
      vif.exercise();
      phase.drop_objection(this);
    endtask
  endclass
  initial begin
    uvm_config_db#(virtual operator_if)::set(null, "*", "bus", bus);
    run_test();
  end
endmodule
