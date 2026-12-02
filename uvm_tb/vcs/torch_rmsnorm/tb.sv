`timescale 1ns/1ps
`include "uvm_macros.svh"
interface operator_if(input logic clk);
  import uvm_pkg::*;
  logic rst_n, start, valid, which;
  logic [15:0] eps;
  logic [255:0] x, gamma;
  logic [1:0] ov, last, done;
  logic [255:0] y[2];
  logic [31:0] variance[2];
  logic [15:0] gain[2];
  function automatic longint clip16(longint x);
    return x < -32768 ? -32768 : (x > 32767 ? 32767 : x);
  endfunction
  task automatic exercise();
    string path;
    int fd,dim,epsilon,var_ref,gain_ref,fields,frames,bad,lanes,got;
    logic [1023:0] v,ideal;
    logic [255:0] g;
    longint signed value,weight,norm,lane_ref,observed,gain_value,math_ref;
    real bound,diff;
    if (!$value$plusargs("VECTORS=%s",path)) `uvm_fatal("INPUT","missing file")
    fd=$fopen(path,"r"); if (!fd) `uvm_fatal("INPUT",path)
    rst_n=0; start=0; valid=0; x=0; gamma=0; eps=0; which=0;
    repeat (3) @(negedge clk);
    rst_n=1;
    while (1) begin
      fields=$fscanf(fd,"%d %d %d %d %h %h %h",dim,epsilon,var_ref,gain_ref,v,g,ideal);
      if (fields!=7) break;
      which=(dim==64); eps=epsilon; gamma=g;
      for (int chunk=0; chunk<dim/16; chunk++) begin
        start=(chunk==0); valid=1; x=v[chunk*256+:256];
        @(negedge clk); start=0; valid=0;
        if (chunk+1<dim/16 && (frames+chunk)%3==0) @(negedge clk);
      end
      got=0;
      for (int wait_clk=0;wait_clk<16 && got<dim/16;wait_clk++) begin
        @(posedge clk); #1;
        if (ov[which]===1'b1) begin
          gain_value=$unsigned(gain[which]);
          if ($isunknown({variance[which],gain[which],y[which]}) ||
              variance[which]!==var_ref || gain_value<gain_ref-1 || gain_value>gain_ref+1 ||
              {last[which],done[which]}!=={2{got==dim/16-1}}) begin
            if (bad<4) `uvm_error("RMS_STATE",$sformatf("frame=%0d D=%0d variance=%0d expected=%0d gain=%0d expected=%0d",frames,dim,variance[which],var_ref,gain_value,gain_ref))
            bad++;
          end
          for (int j=0;j<16;j++) begin
            value=$signed(v[(got*16+j)*16+:16]); weight=$signed(g[j*16+:16]);
            norm=(value*gain_value+128)>>>8;
            lane_ref=clip16((norm*weight+128)>>>8);
            observed=$signed(y[which][j*16+:16]); math_ref=$signed(ideal[(got*16+j)*16+:16]);
            diff=$itor(observed-math_ref); if (diff<0) diff=-diff;
            // Gain quantization, stage rounding, and the truncated integer mean.
            bound=2.0+$itor(weight<0 ? -weight : weight)/512.0 +
              $itor(value<0 ? -value : value)*$itor(weight<0 ? -weight : weight)*
              (2.0/65536.0 + 0.5/($itor(var_ref)*$sqrt($itor(var_ref))));
            if (observed!==lane_ref || diff>bound) begin
              if (bad<4) `uvm_error("RMS_LANE",$sformatf("frame=%0d lane=%0d actual=%0d fixed=%0d torch=%0d",frames,got*16+j,observed,lane_ref,math_ref))
              bad++;
            end
            lanes++;
          end
          got++;
        end
        @(negedge clk);
      end
      if (got!=dim/16) `uvm_fatal("RMS_TIMEOUT","missing chunks")
      @(negedge clk); frames++;
    end
    $fclose(fd);
    if (frames!=192 || bad) `uvm_fatal("RMS_SUMMARY",$sformatf("frames=%0d lane_results=%0d errors=%0d",frames,lanes,bad))
    `uvm_info("NEW_UVM_PASS",$sformatf("frames=%0d lane_results=%0d",frames,lanes),UVM_LOW)
  endtask
endinterface

module tb_torch_rmsnorm;
  import uvm_pkg::*;
  bit clk;
  always #5 clk = ~clk;
  operator_if bus(clk);
  for (genvar i=0;i<2;i++) begin : dimension
    taalas_rmsnorm_engine #(.HIDDEN_DIM(i==0 ? 48 : 64)) dut(.clk(clk),.rst_n(bus.rst_n),
      .start_i(bus.start && bus.which==i),.in_valid_i(bus.valid && bus.which==i),
      .x_vec_i(bus.x),.eps_q16_i(bus.eps),.ext_gamma_en_i(1'b1),.gamma_vec_i(bus.gamma),
      .out_valid_o(bus.ov[i]),.out_last_o(bus.last[i]),.done_o(bus.done[i]),.y_vec_o(bus.y[i]),
      .var_eps_o(bus.variance[i]),.inv_rms_q8_8_o(bus.gain[i]),.busy_o(),.fsm_state_o());
  end

  class torch_rmsnorm_test extends uvm_test;
    `uvm_component_utils(torch_rmsnorm_test)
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
