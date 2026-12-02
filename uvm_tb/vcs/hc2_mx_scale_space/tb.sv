`timescale 1ns/1ps
`include "uvm_macros.svh"
interface operator_if(input logic clk);
  import uvm_pkg::*;
  logic rst_n,vi,vo;
  logic [127:0] a,dot;
  logic [7:0] ea,nanflag;
  logic [1023:0] w;
  logic [63:0] ew;
  logic [79:0] exps;
  logic [255:0] fp;
  task automatic exercise();
    string path;
    int fd,fields,count,bad;
    logic launch,ev;
    logic [127:0] va,edot;
    logic [7:0] scale_a,en;
    logic [1023:0] vw;
    logic [63:0] scale_w;
    logic [79:0] ee;
    logic [255:0] ef;
    if (!$value$plusargs("VECTORS=%s",path)) `uvm_fatal("INPUT","missing vector path")
    fd=$fopen(path,"r"); if (!fd) `uvm_fatal("INPUT",path)
    rst_n=0; vi=0; a=0; ea=0; w=0; ew=0;
    repeat (3) @(negedge clk);
    rst_n=1;
    while (1) begin
      fields=$fscanf(fd,"%h %h %h %h %h %h %h %h %h %h",launch,va,scale_a,vw,scale_w,ev,edot,ee,ef,en);
      if (fields!=10) break;
      {vi,a,ea,w,ew}={launch,va,scale_a,vw,scale_w};
      @(posedge clk); #1;
      if ($test$plusargs("FLIP") && count==111 && ev) ef[224]=~ef[224];
      if (vo!==ev || (ev && {dot,exps,fp,nanflag}!=={edot,ee,ef,en})) begin
        if (bad<4) `uvm_error("MX_VALUE",$sformatf("block=%0d expfp=%h fp=%h expdot=%h dot=%h",count,ef,fp,edot,dot))
        bad++;
      end
      count+=ev;
      @(negedge clk);
    end
    $fclose(fd);
    if (count!=8192 || bad) `uvm_fatal("MX_SUMMARY",$sformatf("blocks=%0d errors=%0d",count,bad))
    `uvm_info("NEW_UVM_PASS",$sformatf("blocks=%0d lane_results=%0d",count,count*8),UVM_LOW)
  endtask
endinterface

module tb_hc2_mx_scale_space;
  import uvm_pkg::*;
  bit clk;
  always #5 clk = ~clk;
  operator_if bus(clk);
  taalas_mxfp4_hc2_mac_lane dut(.clk(clk),.rst_n(bus.rst_n),.valid_i(bus.vi),.valid_o(bus.vo),
    .act_mxfp4_i(bus.a),.act_e8m0_i(bus.ea),.w_mxfp4_i(bus.w),.w_e8m0_i(bus.ew),
    .dot_int16_o(bus.dot),.exp_comb_o(bus.exps),.fp32_out_o(bus.fp),.nan_flag_o(bus.nanflag));

  class hc2_mx_scale_space_test extends uvm_test;
    `uvm_component_utils(hc2_mx_scale_space_test)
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
