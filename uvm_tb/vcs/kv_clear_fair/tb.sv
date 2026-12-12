`timescale 1ns/1ps
`include "uvm_macros.svh"
interface clear_if(input logic clk);
  logic rst_n, idle, csr, host, busy, grant;
  logic [5:0] a,b,id;
endinterface
package clear_pkg;
  import uvm_pkg::*;
  class clear_fair_test extends uvm_test;
    `uvm_component_utils(clear_fair_test)
    virtual clear_if v;
    bit [63:0] pending, seen;
    int cursor, grants, collisions, repeated;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    task tick(bit idle, bit csr, int a, bit host, int b);
      bit expect_grant, expect_busy;
      int selected;
      @(negedge v.clk);
      v.idle=idle; v.csr=csr; v.host=host; v.a=a; v.b=b; #1;
      expect_busy=(|pending) || csr || host;
      expect_grant=idle && (|pending);
      if ({v.busy,v.grant} !== {expect_busy,expect_grant})
        `uvm_fatal("FENCE","wrong busy/grant or cleared while active")
      if(expect_grant) begin
        selected=cursor;
        while (!pending[selected]) selected=(selected+1)%64;
        if(v.id!==6'(selected))
          `uvm_fatal("ORDER",$sformatf("expected %0d, got %0d",selected,v.id))
        pending[selected]=0; seen[selected]=1; grants++;
        if((csr && a==selected) || (host && b==selected)) repeated++;
        cursor=(selected+1)%64;
      end
      if(csr && host && a==b) collisions++;
      if(csr) pending[a]=1;
      if(host) pending[b]=1;
    endtask
    task run_phase(uvm_phase phase);
      phase.raise_objection(this);
      if(!uvm_config_db#(virtual clear_if)::get(this,"","vif",v))
        `uvm_fatal("CONFIG","missing clear interface")
      v.rst_n=0; v.idle=0; v.host=0; v.csr=0; v.a=0; v.b=0;
      repeat(3) @(negedge v.clk); v.rst_n=1;
      // Queue all 64 while blocked. A continuous low ID must not starve 63.
      for(int i=0;i<32;i++) tick(0,1,i,1,63-i);
      repeat(64) tick(1,1,0,1,0);
      if(!(&seen)) `uvm_fatal("STARVE","64 grants missed a pending slot")
      repeat(4096) tick($urandom_range(1),$urandom_range(1),$urandom_range(63),
                        $urandom_range(1),$urandom_range(63));
      repeat(65) tick(1,0,0,0,0);
      if(v.busy!==0 || |pending || !collisions || !repeated)
        `uvm_fatal("DRAIN","missing drain or collision coverage")
      `uvm_info("NEW_UVM_PASS",$sformatf("slots=64 grants=%0d coalesced=%0d reissued=%0d",grants,collisions,repeated),UVM_NONE)
      phase.drop_objection(this);
    endtask
  endclass
endpackage
module tb_clear_fair;
  import uvm_pkg::*; import clear_pkg::*;
  bit clk; always #5 clk=~clk;
  clear_if v(clk);
  taalas_kv_clear_fence #(.SLOTS(64)) dut(
    .clk(clk), .rst_n(v.rst_n), .pipeline_idle_i(v.idle),
    .csr_clear_i(v.csr), .csr_slot_i(v.a), .user_clear_i(v.host), .user_slot_i(v.b),
    .busy_o(v.busy), .clear_o(v.grant), .slot_o(v.id));
  initial begin
    uvm_config_db#(virtual clear_if)::set(null,"*","vif",v);
    run_test();
  end
endmodule
