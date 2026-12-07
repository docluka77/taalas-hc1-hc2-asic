`include "uvm_macros.svh"
import uvm_pkg::*;
interface completion_if;
  bit finished;
endinterface
class users_test extends uvm_test;
  `uvm_component_utils(users_test)
  function new(string name,uvm_component parent);super.new(name,parent);endfunction
  task run_phase(uvm_phase phase);
    virtual completion_if v;
    phase.raise_objection(this);
    if(!uvm_config_db#(virtual completion_if)::get(this,"","v",v)) `uvm_fatal("CFG","interface")
    wait(v.finished);
    `uvm_info("NEW_UVM_PASS","checked dispatch, every layer, physical KV addresses and host drain",UVM_NONE)
    phase.drop_objection(this);
  endtask
endclass
module tb_many_users;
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
`ifdef TAALAS_KV_PIPELINE_TEST
 localparam bit KV_PIPELINE = 1'b1;
 `ifdef TAALAS_KV_SG13G2
 localparam bit KV_SG13 = 1'b1;
 `else
 localparam bit KV_SG13 = 1'b0;
 `endif
 initial $display("KV_MODE pipeline=%0d sg13=%0d", KV_PIPELINE, KV_SG13);
`else
 localparam bit KV_PIPELINE = 1'b0;
`endif
  taalas_hc1_32layer_reticle_top #(.LEGACY_EMBED8(1),.NUM_USERS(N),.QUEUED_USERS(1),.KV_ECC_PIPELINE(KV_PIPELINE)) dut(
    .clk(clk),.rst_n(rst_n),.usr_req_valid_i(valid),.usr_req_ready_o(ready),
    .usr_req_tok_id_i(ids),.usr_pause_i(pause),.inter_token_cooldown_i('0),
    .usr_cfg_we_i(1'b0),.usr_cfg_slot_i('0),.usr_cfg_lora_rank_i('0),.usr_cfg_lora_alpha_i('0),
    .usr_cfg_hc2_mode_i(1'b0),.usr_cfg_kv_clear_i(1'b0),
    .s_axi_awaddr(16'h04),.s_axi_awvalid(aw),.s_axi_awready(awready),.s_axi_wdata(wd),
    .s_axi_wstrb(4'hf),.s_axi_wvalid(aw),.s_axi_wready(wready),.s_axi_bready(1'b1),
    .s_axi_araddr(16'h24),.s_axi_arvalid(ar),.s_axi_arready(arready),.s_axi_rvalid(rvalid),
    .s_axi_rdata(rd),.s_axi_rready(1'b1),.c2c_ext_en_i(1'b0),.c2c_rx_valid_i(1'b0),
    .c2c_rx_flit_i('0),.c2c_tx_ready_i(1'b1),.token_sampled_pulse_o(sampled),
    .last_sampled_token_o(result),.sampled_user_slot_o(owner),.sampled_user_tok_pos_o(pos),
    .user_completed_cnt_flat_o(completed));
  logic [19:0] tok[N][16], gold[N][16], last[N];
  logic [255:0] vec[N][16][32];
  int goal[N],enq[N],issued[N],done[N],waits[N],order[N*16],positions[N*16];
  int layer_count[32],writes[32],reads[32];
  int total,sent,retired,drained,rr,cycle,first,last_cycle,peak,max_wait,stalls,pauses;
  bit checking,feedback;
  string file;
  task automatic control(input logic [31:0] word);
    @(negedge clk);aw=1;wd=word;
    @(posedge clk);if(!(awready&&wready)) `uvm_fatal("AXI","control write")
    @(negedge clk);aw=0;
  endtask
  for(genvar l=0;l<32;l++) begin: monitor
`ifdef TAALAS_KV_PIPELINE_TEST
    `include "kv_pipeline_probe.svh"
`endif
    wire mem=dut.gen_layer_tiles[l].u_layer_tile.sram_req_valid;
    wire wr=dut.gen_layer_tiles[l].u_layer_tile.sram_req_we;
    wire [15:0] row=dut.gen_layer_tiles[l].u_layer_tile.u_sram_macro.req_row_i;
    always @(posedge clk) if(checking) begin
      int t,u,p;
      t=layer_count[l];
      if(mem || dut.tile_done_pulse[l]) begin
        if(t>=sent) `uvm_fatal("ORDER","unexpected layer activity")
        u=order[t];p=positions[t];
        if(dut.tile_slot_q[l]!==W'(u) || dut.tile_tok_pos_q[l]!==12'(p))
          `uvm_fatal("TAG",$sformatf("layer %0d context %0d position %0d",l,u,p))
        if(mem) begin
          if(row!==16'(1024*u+(wr?p:reads[l]))) `uvm_fatal("ROW","KV alias")
          if(wr) writes[l]++; else reads[l]++;
        end
        if(dut.tile_done_pulse[l]) begin
          if(writes[l]!=2 || reads[l]!=p+1 || dut.tile_out_vec[l]!==vec[u][p][l])
            `uvm_fatal("LAYER",$sformatf("layer %0d user %0d position %0d writes %0d reads %0d",l,u,p,writes[l],reads[l]))
          layer_count[l]++;writes[l]=0;reads[l]=0;
        end
      end
    end
  end
  initial begin
    int fd,u,p,k,chosen,idx,seed;
    logic [31:0] rng;
    valid=0;pause=0;ids=0;aw=0;ar=0;wd=0;
    feedback=$test$plusargs("FEEDBACK");
    if(!$value$plusargs("GOLD=%s",file)) `uvm_fatal("CFG","vectors")
    if(!$value$plusargs("TRAFFIC_SEED=%d",seed)) seed=721;
    rng=seed;
    fd=$fopen(file,"r");if(!fd) `uvm_fatal("FILE","vectors")
    while($fscanf(fd,"%d %d",u,p)==2) begin
      if(u<0 || u>=N || p!=goal[u] || p>=16) `uvm_fatal("FILE","order")
      if($fscanf(fd,"%h %h",tok[u][p],gold[u][p])!=2) `uvm_fatal("FILE","token")
      for(int l=0;l<32;l++) if($fscanf(fd,"%h",vec[u][p][l])!=1) `uvm_fatal("FILE","layer")
      goal[u]++;total++;
    end
    $fclose(fd);
    for(int i=0;i<N;i++) if(goal[i]!=(feedback?16:1+(7*i+3)%11)) `uvm_fatal("FILE","short")
    repeat(5) @(negedge clk);rst_n=1;
    repeat(4) @(negedge clk);
    // Fill both entries and leave an unread retirement plus work in flight.
    valid='1;
    repeat(2) @(negedge clk);
    valid=0;
    for(int j=0;j<12000 && !sampled;j++) @(negedge clk);
    if(!sampled || !dut.chip_busy_o) `uvm_fatal("RESET","no live transaction")
    repeat(2) @(negedge clk);
    control(3);
    repeat(3) @(negedge clk);
    if(ready!==0 || dut.pending!==0 || dut.link_valid!==0 || sampled!==0 || completed!==0)
      `uvm_fatal("RESET","stale queued, in-flight or retired context")
    control(1);
    ar=1;@(negedge clk);ar=0;
    if(!rvalid || rd!==0) `uvm_fatal("RESET","stale host result")
    repeat(3) @(negedge clk);
    checking=1;
    while(drained<total && cycle<500000) begin
      for(int i=0;i<N;i++) begin
        rng=rng^(rng<<13);rng=rng^(rng>>17);rng=rng^(rng<<5);
        pause[i]=!feedback && ((cycle<150 && i%3==0) || (cycle%397<85 && (i+cycle/397)%4==0));
        if(!valid[i] && enq[i]<goal[i] && (!feedback || done[i]==enq[i]) &&
           (feedback || rng[5:0]==0 || cycle==0)) begin
          valid[i]=1;
          ids[20*i+:20]=(feedback && enq[i]>0)?last[i]:tok[i][enq[i]];
        end
      end
      ar=(drained<retired);
      @(posedge clk);cycle++;
      if($isunknown({ready,sampled,dut.launch_fire}) || !$onehot0(dut.dispatch))
        `uvm_fatal("X","bad control")
      chosen=-1;
      for(int j=0;j<N;j++) begin
        idx=(rr+j)%N;
        if(ready[idx] !== (enq[idx]-issued[idx]<2)) `uvm_fatal("READY","independent queue capacity")
        if(chosen<0 && enq[idx]>issued[idx] && !pause[idx]) chosen=idx;
        if(valid[idx]&&!ready[idx]) stalls++;
        if(pause[idx]&&enq[idx]>issued[idx]) pauses++;
      end
      if(dut.launch_fire !== (chosen>=0 && dut.can_launch_tok)) `uvm_fatal("WORK","missed or spurious dispatch")
      if(dut.launch_fire) begin
        u=chosen;p=issued[u];
        if(dut.launch_slot!==W'(u) || dut.launch_tok_pos!==12'(p) || dut.launch_tok_id!==tok[u][p])
          `uvm_fatal("GRANT",$sformatf("expected user %0d pos %0d",u,p))
        for(int i=0;i<N;i++) begin
          if(i==u || pause[i] || enq[i]==issued[i]) waits[i]=0;
          else waits[i]++;
          if(waits[i]>=N) `uvm_fatal("FAIR","continuously eligible user starved")
          if(waits[i]>max_wait) max_wait=waits[i];
        end
        if(sent==0) first=cycle;
        order[sent]=u;positions[sent]=p;sent++;issued[u]++;rr=(u+1)%N;
      end
      for(int i=0;i<N;i++) begin
        if(pause[i]) waits[i]=0;
        if(valid[i]&&ready[i]) enq[i]++;
      end
      if(sampled) begin
        if(retired>=sent) `uvm_fatal("EXTRA","unissued token")
        u=order[retired];p=positions[retired];
        if(owner!==W'(u) || pos!==12'(p) || result!==gold[u][p] || done[u]!=p)
          `uvm_fatal("SAMPLE","owner, position or ID")
        last[u]=result;done[u]++;retired++;last_cycle=cycle;
      end
      if(sent-retired>peak) peak=sent-retired;
      if(ar && !arready) `uvm_fatal("AXI","read blocked")
      begin
        logic [N-1:0] accepted;
        accepted=valid & ready;
        @(negedge clk);valid &= ~accepted;
      end
      if(ar) begin
        u=order[drained];p=positions[drained];
        if(!rvalid || rd!=={6'd0,(N>8?6'(u):6'd0),gold[u][p]}) `uvm_fatal("HOST","FIFO owner or result")
        drained++;
      end
    end
    if(drained!=total || sent!=total || dut.pending!=0 || (!feedback && (!stalls || !pauses)))
      `uvm_fatal("DRAIN","timeout or missing backpressure")
    for(int i=0;i<N;i++) if(done[i]!=goal[i] || completed[16*i+:16]!==16'(goal[i])) `uvm_fatal("COUNT","user")
    for(int l=0;l<32;l++) if(layer_count[l]!=total) `uvm_fatal("COUNT","layer")
    $display("USER_RATE users=%0d feedback=%0d tokens=%0d elapsed=%0d peak=%0d max_bypass=%0d stalls=%0d paused=%0d",N,feedback,total,last_cycle-first+1,peak,max_wait,stalls,pauses);
    v.finished=1;
  end
endmodule
