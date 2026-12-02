`timescale 1ns/1ps
`include "uvm_macros.svh"
interface operator_if(input logic clk);
  import uvm_pkg::*;
  logic rst_n, vi, first_g, last_g, rne, wide, lora, vo, sat;
  logic [15:0] asum, asc;
  logic [383:0] raw;
  logic [255:0] ws, delta, result;
  logic [127:0] zp;
  logic [511:0] acc;
  task automatic exercise();
    logic [5:0] ctrl;
    logic [15:0] va, vs;
    logic [383:0] vr;
    logic [255:0] vw, vd;
    logic [127:0] vz;
    string path;
    int fd, fields, checked, bad, cycles;
    logic ev, es;
    logic [255:0] ed;
    logic [511:0] ea;
    if (!$value$plusargs("VECTORS=%s", path)) `uvm_fatal("INPUT", "missing vector path")
    fd = $fopen(path, "r");
    if (!fd) `uvm_fatal("INPUT", path)
    rst_n=0; vi=0; raw=0; ws=0; zp=0; delta=0; asum=0; asc=0; wide=0; rne=0;
    repeat (3) @(negedge clk);
    rst_n=1;
    while (1) begin
      fields=$fscanf(fd,"%h %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h",
                     ctrl[5],ctrl[4],ctrl[3],ctrl[2],ctrl[1],ctrl[0],va,vs,vr,vw,vz,vd,ev,ed,ea,es);
      if (fields != 16) break;
      {vi,first_g,last_g,rne,wide,lora} = ctrl;
      {asum,asc,raw,ws,zp,delta} = {va,vs,vr,vw,vz,vd};
      @(posedge clk); #1;
      if (vo !== ev || (ev && {result,acc,sat} !== {ed,ea,es})) begin
        if (bad < 4) `uvm_error("DEQUANT", $sformatf("cycle=%0d valid=%b/%b channel0 expected=%0d actual=%0d exp_bus=%h actual_bus=%h",cycles,ev,vo,$signed(ed[15:0]),$signed(result[15:0]),ed,result))
        bad++;
      end
      checked += ev; cycles++;
      @(negedge clk);
    end
    $fclose(fd);
    if (cycles != 520 || checked != 155) `uvm_fatal("COUNT",$sformatf("cycles=%0d outputs=%0d",cycles,checked))
    if (bad) `uvm_fatal("DEQUANT_SUMMARY",$sformatf("%0d failing output cycles",bad))
    `uvm_info("NEW_UVM_PASS",$sformatf("cycles=%0d outputs=%0d channels=%0d",cycles,checked,16*checked),UVM_LOW)
  endtask
endinterface

module tb_group_dequant_modes;
  import uvm_pkg::*;
  bit clk;
  always #5 clk = ~clk;
  operator_if bus(clk);
  taalas_group_dequant_scale_unit dut(
    .clk(clk), .rst_n(bus.rst_n), .valid_i(bus.vi), .first_group_i(bus.first_g),
    .last_group_i(bus.last_g), .raw_acc_i(bus.raw), .act_sum_i(bus.asum),
    .w_scale_i(bus.ws), .act_scale_i(bus.asc), .w_zp_i(bus.zp), .lora_delta_i(bus.delta),
    .lora_en_i(bus.lora), .wide_zp_en_i(bus.wide), .rne_round_en_i(bus.rne),
    .valid_o(bus.vo), .dequant_out_o(bus.result), .acc_fp32_o(bus.acc), .sat_flag_o(bus.sat));

  class group_dequant_modes_test extends uvm_test;
    `uvm_component_utils(group_dequant_modes_test)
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
