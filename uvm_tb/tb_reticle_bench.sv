`include "uvm_macros.svh"
import uvm_pkg::*;
interface completion_if;
  bit finished;
endinterface
class bench_test extends uvm_test;
  `uvm_component_utils(bench_test)
  function new(string name,uvm_component parent);super.new(name,parent);endfunction
  task run_phase(uvm_phase phase);
    virtual completion_if v;
    phase.raise_objection(this);
    if(!uvm_config_db#(virtual completion_if)::get(this,"","v",v)) `uvm_fatal("CFG","interface")
    wait(v.finished);
    `uvm_info("NEW_UVM_PASS","retirement trace complete, run check.py for bit checks and metrics",UVM_NONE)
    phase.drop_objection(this);
  endtask
endclass
module tb_reticle_bench;
  localparam int N=`USERS, W=$clog2(N);
  bit clk,rst_n;
  always #5 clk=~clk;
  completion_if v();
  initial begin
    uvm_config_db#(virtual completion_if)::set(null,"*","v",v);
    run_test();
  end
  logic [N-1:0] valid,pause,ready;
  logic [20*N-1:0] ids;
  logic [W-1:0] owner;
  logic [11:0] pos;
  logic sampled,aw,ar,awready,wready,arready,rvalid;
  logic [31:0] wd,rd;
  logic [19:0] result;
  logic [16*N-1:0] completed;
  taalas_hc1_32layer_reticle_top #(.LEGACY_EMBED8(1),.NUM_USERS(N),.QUEUED_USERS(1),.KV_CONTEXT_DEPTH(2048),.KV_ECC_PIPELINE(1)) dut(
    .clk(clk),.rst_n(rst_n),.usr_req_valid_i(valid),.usr_req_ready_o(ready),
    .usr_req_tok_id_i(ids),.usr_pause_i(pause),.inter_token_cooldown_i('0),
    .usr_cfg_we_i(1'b0),.usr_cfg_slot_i('0),.usr_cfg_lora_rank_i('0),.usr_cfg_lora_alpha_i('0),
    .usr_cfg_hc2_mode_i(1'b0),.usr_cfg_kv_clear_i(1'b0),
    .s_axi_awaddr(16'h04),.s_axi_awvalid(aw),.s_axi_awready(awready),.s_axi_wdata(wd),
    .s_axi_wstrb(4'hf),.s_axi_wvalid(aw),.s_axi_wready(wready),.s_axi_bready(1'b1),
    .s_axi_araddr(16'h24),.s_axi_arvalid(ar),.s_axi_arready(arready),.s_axi_rvalid(rvalid),
    .s_axi_rdata(rd),.s_axi_rready(1'b1),.c2c_ext_en_i(1'b0),.c2c_rx_valid_i(1'b0),
    .c2c_rx_tok_pos_i('0),.c2c_rx_flit_i('0),.c2c_tx_ready_i(1'b1),.token_sampled_pulse_o(sampled),
    .last_sampled_token_o(result),.sampled_user_slot_o(owner),.sampled_user_tok_pos_o(pos),
    .user_completed_cnt_flat_o(completed));
  int offset;
  int users, prompt, outputs, positions, cycle, retired, drained, trace;
  int enqueued[N], received[N];
  logic [19:0] feedback[N];
  logic [31:0] expected_fifo[$];
  bit running;

  // The trace records the DUT's actual payloads. The independent checker
  // reconstructs every layer from the input stream after simulation.
  for (genvar l=0; l<32; l++) begin : monitor
    always @(posedge clk) if (running && dut.tile_done_pulse[l]) begin
      $fdisplay(trace,"L %0d %0d %0d %064h",l,dut.tile_slot_q[l],
                dut.tile_tok_pos_q[l],dut.tile_out_vec[l]);
    end
  end

  initial begin
    logic [N-1:0] accepted;
    logic [31:0] expected;
    if (!$value$plusargs("ACTIVE=%d",users) ||
        !$value$plusargs("PROMPT=%d",prompt) ||
        !$value$plusargs("OUTPUTS=%d",outputs))
      `uvm_fatal("CFG","need ACTIVE, PROMPT and OUTPUTS")
    if (!$value$plusargs("OFFSET=%d",offset)) offset=0;
    if (offset<0 || offset>127744 || offset%256!=0) `uvm_fatal("CFG","invalid prompt offset")
    positions=prompt+outputs-1;
    if (users<1 || users>N || prompt<1 || outputs<2 || positions>2048)
      `uvm_fatal("CFG","invalid shape")
    trace=$fopen("events.txt","w");
    if (!trace) `uvm_fatal("FILE","events.txt")
    $fdisplay(trace,"CONFIG %0d %0d %0d %0d",N,users,prompt,outputs);
    if (offset) $fdisplay(trace,"OFFSET %0d",offset);
    valid=0;pause=0;ids=0;aw=0;ar=0;wd=1;
    repeat(5) @(negedge clk);
    rst_n=1;
    repeat(8) @(negedge clk);
    aw=1;
    @(posedge clk);
    if (!(awready && wready)) `uvm_fatal("AXI","enable")
    @(negedge clk);
    aw=0;
    running=1;
    while (drained<users*positions && cycle<250000000) begin
      for (int u=0; u<users; u++) begin
        if (!valid[u] && enqueued[u]<positions &&
            (enqueued[u]<prompt || received[u]==enqueued[u])) begin
          valid[u]=1;
          ids[20*u+:20]=(enqueued[u]<prompt) ?
              offset+((53+73*u+31*enqueued[u])%256) : feedback[u];
        end
      end
      ar=(drained<retired);
      @(posedge clk);
      cycle++;
      if ($isunknown({ready,sampled,dut.launch_fire})) `uvm_fatal("X","control")
      accepted=valid & ready;
      for (int u=0; u<users; u++) if (accepted[u]) begin
        $fdisplay(trace,"A %0d %0d %0d %05h",cycle,u,enqueued[u],ids[20*u+:20]);
        enqueued[u]++;
      end
      if (dut.launch_fire)
        $fdisplay(trace,"I %0d %0d %0d %05h",cycle,dut.launch_slot,dut.launch_tok_pos,dut.launch_tok_id);
      if (sampled) begin
        if ($isunknown({owner,pos,result}) || owner>=users ||
            dut.sampled_ecc_ded_o!==0 || pos!=received[owner])
          `uvm_fatal("SAMPLE","invalid tag, result or ECC")
        feedback[owner]=result;
        received[owner]++;
        retired++;
        expected_fifo.push_back({6'd0,(N>8?6'(owner):6'd0),result});
        $fdisplay(trace,"R %0d %0d %0d %05h",cycle,owner,pos,result);
        if ((retired%64)==0) begin
          $display("BENCH retired=%0d cycles=%0d",retired,cycle);
          $fflush(trace);
        end
      end
      if (ar && !arready) `uvm_fatal("AXI","read denied")
      @(negedge clk);
      valid &= ~accepted;
      if (ar) begin
        expected=expected_fifo.pop_front();
        if (rvalid!==1 || rd!==expected) `uvm_fatal("AXI","egress mismatch")
        drained++;
        $fdisplay(trace,"H %0d %08h",cycle,rd);
      end
    end
    if (drained!=users*positions || retired!=drained || dut.chip_busy_o!==0)
      `uvm_fatal("COUNT","timeout or outstanding work")
    for (int u=0; u<N; u++)
      if (completed[16*u+:16] !== (u<users ? positions : 0))
        `uvm_fatal("COUNT","per-slot completion")
    $fclose(trace);
    v.finished=1;
  end
endmodule
