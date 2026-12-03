`timescale 1ns/1ps
`include "uvm_macros.svh"

// The arithmetic oracle uses signed integer division on the final accumulator.
// The separate host-driven long tests also check the entire upstream calculation.
interface pipeline_if(input logic clk);
  import uvm_pkg::*;
  logic rst_n, start_seq, valid, last, convert, step, done;
  logic [15:0] scale;
  logic [1023:0] q, y;
  logic [255:0] k, v;
  logic [63:0] maximum;
  logic [95:0] denom;
  wire signed [48:0] acc [0:3][0:15];
  wire [32:0] divisor [0:3];

  typedef struct packed {
    int due;
    logic [1023:0] value;
  } expected_t;
  expected_t pending[$];
  int cycle, latency, outputs, consecutive, peak, trace_fd, flushed;
  bit previous_valid, previous_last;
  logic [1023:0] held;
  int unsigned rng;

  function automatic int unsigned sample_word();
    rng = rng * 1664525 + 1013904223;
    return rng;
  endfunction

  function automatic logic [15:0] rounded(input longint numerator, denominator);
    longint biased, quotient;
    biased = numerator + denominator / 2;
    quotient = biased / denominator;
    // SystemVerilog truncates signed division toward zero.
    if (biased < 0 && biased % denominator != 0) quotient--;
    if (quotient < -32768) return 16'h8000;
    if (quotient >  32767) return 16'h7fff;
    return quotient[15:0];
  endfunction

  task automatic tick();
    expected_t item;
    bit due;
    @(negedge clk);
    cycle++;
    if (!rst_n) begin
      flushed += pending.size();
      pending.delete();
      previous_valid = 0;
      previous_last = 0;
      consecutive = 0;
      held = '0;
      if ({done,step,y} !== '0) `uvm_fatal("RESET","stale result during reset")
      return;
    end
    if (step !== previous_valid) `uvm_fatal("STEP","lost or extra KV step")
    if (step && $isunknown({maximum,denom})) `uvm_fatal("STEP","unknown telemetry")
    if (trace_fd && step) $fdisplay(trace_fd,"S %0d %h %h",cycle,maximum,denom);
    if (previous_last) begin
      item.due = cycle - 1 + latency;
      for (int h=0; h<4; h++) begin
        if ($isunknown(divisor[h]) || divisor[h]==0) `uvm_fatal("DIVISOR","invalid denominator")
        for (int lane=0; lane<16; lane++) begin
          if ($isunknown(acc[h][lane])) `uvm_fatal("ACC","unknown numerator")
          item.value[16*(16*h+lane)+:16] = rounded($signed(acc[h][lane]),$signed({1'b0,divisor[h]}));
        end
      end
      pending.push_back(item);
    end
    due = 0;
    if (pending.size()!=0) due = pending[0].due==cycle;
    if (done !== due)
      `uvm_fatal("LATENCY",$sformatf("cycle=%0d expected=%b actual=%b",cycle,due,done))
    if (done) begin
      item = pending.pop_front();
      if (y !== item.value)
        `uvm_fatal("QUOTIENT",$sformatf("cycle=%0d expected=%h actual=%h",cycle,item.value,y))
      if (trace_fd) $fdisplay(trace_fd,"Y %0d %h",cycle-latency,y);
      held = y;
      outputs++;
      consecutive++;
      if (consecutive > peak) peak = consecutive;
    end else begin
      consecutive = 0;
      if (y !== held) `uvm_fatal("HOLD","output changed without valid")
    end
    previous_valid = valid;
    previous_last = valid && last;
  endtask

  task automatic idle(input int count);
    start_seq=0; valid=0; last=0;
    repeat(count) tick();
  endtask

  task automatic send(input int length, mode);
    scale = sample_word();
    convert = sample_word() >> 31;
    for (int i=0; i<64; i++) q[16*i+:16] = sample_word() >> 16;
    if (mode!=0) q='0;
    for (int t=0; t<length; t++) begin
      if (mode==0 && (sample_word() >> 28)==0) idle(1);
      start_seq = t==0;
      valid = 1;
      last = t==length-1;
      for (int i=0; i<16; i++) begin
        k[16*i+:16] = sample_word() >> 16;
        v[16*i+:16] = sample_word() >> 16;
        if (mode==1) begin
          case (i%4)
            0: v[16*i+:16] = 16'h8000;
            1: v[16*i+:16] = 16'h7fff;
            2: v[16*i+:16] = t[0] ? -16'sd2 : -16'sd1;
            3: v[16*i+:16] = t[0] ? 16'sd2 : 16'sd1;
          endcase
        end
      end
      tick();
    end
  endtask

  task automatic exercise();
    string trace_path;
    int length, begin_cycle, begin_outputs;
    if (!$value$plusargs("LATENCY=%d",latency)) latency=10;
    if ($value$plusargs("TRACE=%s",trace_path)) begin
      trace_fd=$fopen(trace_path,"w");
      if (!trace_fd) `uvm_fatal("TRACE","cannot open trace")
    end
    rng=32'h84b2fd17;
    rst_n=0; idle(3); rst_n=1;
    // Flush one pending result before either revision can retire it.
    send(1,1);
    idle(1);
    rst_n=0; idle(2); rst_n=1;
    idle(12);
    if (flushed!=1 || outputs!=0) `uvm_fatal("FLUSH","reset coverage")
    begin_cycle=cycle;
    repeat(256) send(1,2);
    idle(latency);
    if (outputs!=256 || peak!=256) `uvm_fatal("RATE","singleton throughput")
    $display("FLASH_RATE latency=%0d singleton_results=%0d elapsed=%0d consecutive=%0d",
             latency,outputs,cycle-begin_cycle,peak);
    idle(12-latency);
    send(2,1);
    for (int i=0; i<512; i++) begin
      length=1+((sample_word() >> 16)%31);
      send(length,0);
    end
    idle(12);
    begin_cycle=cycle;
    begin_outputs=outputs;
    repeat(4) send(513,2);
    idle(latency);
    if (outputs-begin_outputs!=4) `uvm_fatal("RATE","missing 513-beat output")
    $display("FLASH_RATE context=513 sequences=4 elapsed=%0d",cycle-begin_cycle);
    idle(12-latency);
    send(131072,1);
    idle(1);
    for (int h=0; h<4; h++)
      if (divisor[h]!==33'h100000000) `uvm_fatal("RANGE","denominator lost bit 32")
    idle(12);
    if (pending.size()!=0 || outputs!=774) `uvm_fatal("COUNT","result count or drain")
    if (trace_fd) begin
      $fclose(trace_fd);
      trace_fd=0;
    end
    // Occupy every normalization stage, flush all outstanding results,
    // and check that the very first post-reset sequence is still accepted.
    repeat(latency-1) send(1,2);
    idle(1);
    rst_n=0; idle(2); rst_n=1;
    send(2,1);
    idle(12);
    if (flushed!=latency || outputs!=775 || pending.size()!=0)
      `uvm_fatal("FLUSH","lost first new result or leaked a pre-reset result")
    `uvm_info("NEW_UVM_PASS",$sformatf("outputs=%0d lanes=%0d flushed=%0d",outputs,outputs*64,flushed),UVM_LOW)
  endtask
endinterface

module tb_flash_pipeline;
  import uvm_pkg::*;
  bit clk;
  always #5 clk=~clk;
  pipeline_if bus(clk);
  taalas_flash_decode_attention dut(
    .clk(clk), .rst_n(bus.rst_n), .start_seq_i(bus.start_seq),
    .kv_valid_i(bus.valid), .kv_last_i(bus.last), .q_heads_i(bus.q),
    .k_shared_i(bus.k), .v_shared_i(bus.v), .scale_log2e_q8_8_i(bus.scale),
    .log2e_scale_en_i(bus.convert), .step_valid_o(bus.step), .out_valid_o(bus.done),
    .attn_out_o(bus.y), .max_score_o(bus.maximum), .denom_sum_o(bus.denom));
  for (genvar h=0; h<4; h++) begin
    assign bus.divisor[h]=dut.run_denom_q[h];
    for (genvar lane=0; lane<16; lane++)
      `ifdef RETIMED_ACC
      assign bus.acc[h][lane]=dut.next_acc_d[h][lane];
      `else
      assign bus.acc[h][lane]=dut.run_acc_q[h][lane];
      `endif
  end

  `ifdef CHECK_DIVISION
  // Reach rounding and saturation boundaries that the normal weighted
  // average rarely visits. Call the actual RTL functions at full width.
  task automatic check_ratio(input longint numerator, denominator);
    logic [65:0] partial;
    logic [15:0] actual, expected;
    `ifdef FIRST_PAIR
    partial = dut.first_pair(numerator[48:0],denominator[32:0]);
    for (int bit_index=13; bit_index>=1; bit_index-=2)
    `else
    partial = dut.begin_division(numerator[48:0], denominator[32:0]);
    for (int bit_index=15; bit_index>=1; bit_index-=2)
    `endif
      partial = dut.divide_bits(partial,denominator[32:0],bit_index);
    actual = partial[15:0] ^ 16'h8000;
    expected = bus.rounded(numerator,denominator);
    if (actual !== expected)
      `uvm_fatal("RATIO",$sformatf("A=%0d D=%0d got=%h expected=%h",numerator,denominator,actual,expected))
  endtask

  initial begin
    longint denominator, boundary;
    int codes[9] = '{-32769,-32768,-32767,-2,-1,0,1,32766,32767};
    int checked = 0;
    for (int power=1; power<=33; power++) begin
      for (int offset=-1; offset<=1; offset++) begin
        denominator = (64'sd1 << power) + offset;
        if (denominator >= (64'sd1 << 33)) continue;
        check_ratio(-(64'sd1 << 48),denominator);
        check_ratio((64'sd1 << 48)-1,denominator);
        checked += 2;
        foreach (codes[i]) begin
          boundary = codes[i]*denominator - denominator/2;
          for (int delta=-1; delta<=1; delta++) begin
            if (boundary+delta < -(64'sd1 << 48) || boundary+delta >= (64'sd1 << 48)) continue;
            check_ratio(boundary+delta,denominator);
            checked++;
          end
        end
      end
    end
    $display("FLASH_BOUNDARIES ratios=%0d",checked);
  end
  `endif

  class flash_pipeline_test extends uvm_test;
    `uvm_component_utils(flash_pipeline_test)
    function new(string name, uvm_component parent);
      super.new(name,parent);
    endfunction
    task run_phase(uvm_phase phase);
      virtual pipeline_if vif;
      phase.raise_objection(this);
      if (!uvm_config_db#(virtual pipeline_if)::get(this,"","bus",vif))
        `uvm_fatal("CONFIG","missing pipeline interface")
      vif.exercise();
      phase.drop_objection(this);
    endtask
  endclass
  initial begin
    uvm_config_db#(virtual pipeline_if)::set(null,"*","bus",bus);
    run_test();
  end
endmodule
