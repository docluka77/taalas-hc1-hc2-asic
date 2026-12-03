`timescale 1ns/1ps
`include "uvm_macros.svh"
interface operator_if(input logic clk);
  import uvm_pkg::*;
  logic rst,start_seq,valid,last,convert,step,done;
  logic [15:0] scale;
  logic [1023:0] q,y;
  logic [255:0] k,v;
  logic [63:0] maximum;
  logic [95:0] denom;
  task automatic exercise();
    logic si,vi,li,ci; logic [15:0] sc; logic [1023:0] qi; logic [255:0] ki,iv;
    string path; int fd, read, n, seqs, got, want;
    bit es, ed;
    logic [63:0] em; logic [23:0] den;
    logic [1023:0] ey,tol;
    if (!$value$plusargs("VECTORS=%s",path)) `uvm_fatal("VECTOR","need path")
    fd=$fopen(path,"r"); if (!fd) `uvm_fatal("VECTOR","open failed")
    rst=0; valid=0; start_seq=0; repeat(3) @(negedge clk); rst=1;
    while (!$feof(fd)) begin
      read=$fscanf(fd,"%h %h %h %h %h %h %h %h %h %h %h %h %h %h",si,vi,li,sc,ci,qi,ki,iv,es,em,den,ed,ey,tol);
      if(read<1 && $feof(fd)) break;
      if(read!=14) `uvm_fatal("VECTOR","truncated row")
      {start_seq,valid,last,scale,convert,q,k,v}={si,vi,li,sc,ci,qi,ki,iv};
      @(negedge clk);
      if ({step,done}!=={es,ed}) `uvm_fatal("FLASH_VALID",$sformatf("cycle %0d",n))
      if(es && maximum!==em) `uvm_fatal("FLASH_SCORE",$sformatf("cycle %0d expected=%h got=%h",n,em,maximum))
      if(es && den!=0 && denom!=={4{den}}) `uvm_fatal("FLASH_DEN","equal-weight sum")
      if(ed) begin
        for(int i=0;i<64;i++) begin
          got=$signed(y[i*16+:16]); want=$signed(ey[i*16+:16]);
          if($isunknown(y[i*16+:16]) || $signed(got-want)>int'(unsigned'(tol[i*16+:16])) ||
             $signed(want-got)>int'(unsigned'(tol[i*16+:16])))
            `uvm_fatal("FLASH_LANE",$sformatf("sequence=%0d lane=%0d got=%0d want=%0d tol=%0d",seqs,i,got,want,tol[i*16+:16]))
        end
        seqs++;
      end
      n++;
    end
    if(seqs!=10) `uvm_fatal("FLASH_COUNT","missing sequence")
    `uvm_info("NEW_UVM_PASS",$sformatf("sequences=%0d cycles=%0d",seqs,n),UVM_LOW)
  endtask
endinterface

module tb_torch_flash_stream;
  import uvm_pkg::*;
  bit clk;
  always #5 clk = ~clk;
  operator_if bus(clk);
  taalas_flash_decode_attention #(.HEAD_DIM(16),.GQA_RATIO(4)) dut(.clk(clk),.rst_n(bus.rst),.start_seq_i(bus.start_seq),.kv_valid_i(bus.valid),.kv_last_i(bus.last),.q_heads_i(bus.q),.k_shared_i(bus.k),.v_shared_i(bus.v),.scale_log2e_q8_8_i(bus.scale),.log2e_scale_en_i(bus.convert),.step_valid_o(bus.step),.out_valid_o(bus.done),.attn_out_o(bus.y),.max_score_o(bus.maximum),.denom_sum_o(bus.denom));

  class torch_flash_stream_test extends uvm_test;
    `uvm_component_utils(torch_flash_stream_test)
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
