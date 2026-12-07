`include "uvm_macros.svh"
`ifdef RETICLE
  `define NLAYERS 32
`else
  `define NLAYERS 4
`endif
`ifdef MULTI_CONTEXT
  `define MAX_TRIALS 4104
`elsif LONG_CONTEXT
  `define MAX_TRIALS 513
`else
  `define MAX_TRIALS 16
`endif
interface layer_if(input bit clk);
 bit rst,awvalid,wvalid;bit[15:0] addr;bit[31:0] data;logic awready,wready,bvalid;
 logic fifo_ready, final_wait;
 logic issue;
 logic [2:0] issue_slot;
 logic [11:0] issue_pos;
 logic [19:0] issue_token;
 bit[7:0] users;logic[7:0] ready;bit[159:0] ids;
 bit arvalid;bit [15:0] araddr;logic arready,rvalid;logic [31:0] rdata;logic [19:0] sample_id;logic [2:0] sample_slot;logic [11:0] sample_pos;
 logic[`NLAYERS-1:0] done,wire_fire;logic sampled;
 logic[`NLAYERS-1:0][127:0] packet;
 logic[`NLAYERS-1:0][255:0] vec,x,n1,qkv,att,res,n2,had;
endinterface
package layer_tests;
 import uvm_pkg::*;
 class layer_test extends uvm_test;
  `uvm_component_utils(layer_test)
  virtual layer_if v;
  integer fd, trials;
  int token_id[`MAX_TRIALS], slot_id[`MAX_TRIALS], vec_count[`NLAYERS], wire_count[`NLAYERS];
  bit slot_feedback; logic [19:0] sampled_ids[`MAX_TRIALS];
  bit feedback; logic [19:0] previous_token;
  int accepted, retired, peak_inflight, blocked_cycles;
  longint first_issue, first_retire, last_retire;
  logic [255:0] refval[`MAX_TRIALS][`NLAYERS][9];
  logic [127:0] refwire[`MAX_TRIALS][`NLAYERS];
  bit perturb, wave, warm, check_sampler;
  logic [19:0] expected_id[`MAX_TRIALS];
  int expected_pos[`MAX_TRIALS];
  task read_egress(logic [31:0] expected);
    v.araddr='h24;v.arvalid=1;
    @(posedge v.clk);
    if(v.arready!==1) `uvm_fatal("AR","read address not accepted")
    @(negedge v.clk);v.arvalid=0;
    if(v.rvalid!==1 || v.rdata!==expected)
      `uvm_fatal("FIFO_DATA",$sformatf("expected=%h observed=%h",expected,v.rdata))
    @(negedge v.clk);
  endtask
  function new(string n, uvm_component p); super.new(n,p); endfunction
  task load_cases();
   int tok, slot, index;
   for(int t=0;t<trials;t++) begin
    for(int l=0;l<`NLAYERS;l++) begin
     if($fscanf(fd,"%d %d %d",tok,slot,index)!=3 || index!=l)
      `uvm_fatal("VECTOR_FILE","missing layer header")
     if(l==0) begin token_id[t]=tok; slot_id[t]=slot; end
     if(slot!=slot_id[t] || tok!=token_id[t] || slot<0 || slot>7)
      `uvm_fatal("VECTOR_FILE","inconsistent token metadata")
     for(int j=0;j<9;j++)
      if($fscanf(fd,"%h",refval[t][l][j])!=1) `uvm_fatal("VECTOR_FILE","short vector")
     if($fscanf(fd,"%h",refwire[t][l])!=1) `uvm_fatal("VECTOR_FILE","short flit")
    end
   end
  endtask
  task write_word(int a,int d);
   @(negedge v.clk);v.awvalid=1;v.wvalid=1;v.addr=a;v.data=d;
   @(posedge v.clk);if({v.awready,v.wready}!==2'b11) `uvm_fatal("AXI_ACCEPT","write not accepted")
   @(negedge v.clk);v.awvalid=0;v.wvalid=0;
   if(v.bvalid!==1) `uvm_fatal("AXI_B","missing response")
   @(negedge v.clk);
  endtask
  task reset_chip();
   v.users='0;
   v.rst=0; repeat(4) @(negedge v.clk); v.rst=1;
  endtask

  // Read all committed events before driving the next falling edge.
  task tick();
   int t, slot, refill;
   logic [255:0] expected;
   logic [7:0] grants;
   @(posedge v.clk);
   if($isunknown({v.sampled,v.done,v.wire_fire})) `uvm_fatal("VALID_X","unknown control")
   `ifdef RETICLE
   refill=-1;
   grants=v.users & v.ready;
   if($isunknown(grants) || !$onehot0(grants)) `uvm_fatal("GRANT","invalid grant")
   if(|grants) begin
    if(accepted>=trials) `uvm_fatal("GRANT","too many grants")
    slot=slot_id[accepted];
    if(!grants[slot] || v.ids[20*slot+:20]!==20'(token_id[accepted]))
     `uvm_fatal("ORDER","grant/ID differs from expected FIFO order")
    accepted++;
   end
   `endif
   `ifdef MULTI_CONTEXT
   `ifndef RETICLE
   if(v.issue) begin
     if(accepted>=trials || v.issue_slot!==3'(slot_id[accepted]) ||
        v.issue_pos!==12'(expected_pos[accepted]) || v.issue_token!==20'(token_id[accepted]))
       `uvm_fatal("ISSUE","queued slot, position or token mismatch")
     accepted++;
   end
   `endif
   if(v.final_wait) blocked_cycles++;
   if(v.sampled && v.fifo_ready!==1'b1)
     `uvm_fatal("FIFO_DROP",$sformatf("sample %0d retired without space in host FIFO",retired+1))
   if(accepted==1 && first_issue==0) first_issue=$time;
   `endif
   if(accepted-retired>peak_inflight) peak_inflight=accepted-retired;
   for(int l=0;l<`NLAYERS;l++) begin
    if(v.done[l]) begin
     t=vec_count[l];
     if(t>=accepted) `uvm_fatal("DUP_VEC","unexpected layer completion")
     expected=refval[t][l][8];
     if(perturb && l==`NLAYERS-1 && t==0) expected[217]=~expected[217];
     if(v.vec[l]!==expected) begin
      $display("DETAIL t=%0d layer=%0d x=%h/%h n1=%h/%h qkv=%h/%h att=%h/%h res=%h/%h n2=%h/%h had=%h/%h",t,l,v.x[l],refval[t][l][0],v.n1[l],refval[t][l][1],v.qkv[l],refval[t][l][2],v.att[l],refval[t][l][3],v.res[l],refval[t][l][4],v.n2[l],refval[t][l][5],v.had[l],refval[t][l][7]);
      `uvm_fatal("LAYER_VALUE",$sformatf("token=%0d layer=%0d expected=%h observed=%h",token_id[t],l,expected,v.vec[l]))
     end
     vec_count[l]++;
    end
    if(v.wire_fire[l]) begin
     t=wire_count[l];
     if(t>=accepted || v.packet[l]!==refwire[t][l])
      `uvm_fatal("LAYER_FLIT",$sformatf("ordinal=%0d layer=%0d expected=%h observed=%h",t,l,refwire[t][l],v.packet[l]))
     wire_count[l]++;
    end
   end
   if(v.sampled) begin
    `ifdef MULTI_CONTEXT
    if(retired>=accepted) `uvm_fatal("RETIRE","unissued multi-user retirement")
    sampled_ids[retired]=v.sample_id;
    if(slot_feedback && retired+8<trials) refill=retired;
    if (retired==0) first_retire=$time;
    last_retire=$time;
    if ({v.sample_slot,v.sample_pos}!=={3'(slot_id[retired]),12'(expected_pos[retired])})
      `uvm_fatal("MULTI_OWNER","retired context mismatch")
    `endif
    if(retired>=accepted) `uvm_fatal("RETIRE","unexpected retirement")
    if(check_sampler && v.sample_id!==expected_id[retired])
     `uvm_fatal("SAMPLE",$sformatf("ordinal=%0d expected=%h observed=%h",retired,expected_id[retired],v.sample_id))
    `ifdef RETICLE
    if(check_sampler && {v.sample_slot,v.sample_pos}!=={3'(slot_id[retired]),12'(expected_pos[retired])})
     `uvm_fatal("OWNER","sampled user or token position mismatch")
    `endif
    if(feedback) begin
     previous_token=v.sample_id;
     `uvm_info("MODEL_TOKEN",$sformatf("position=%0d token=%05h",retired,previous_token),UVM_LOW)
    end
    retired++;
   end
   @(negedge v.clk);
   `ifdef RETICLE
   v.users &= ~grants;
   `ifdef MULTI_CONTEXT
   if (slot_feedback && refill>=0) begin
     v.ids[20*slot_id[refill]+:20]=sampled_ids[refill];
     v.users[slot_id[refill]]=1;
   end
   if (!slot_feedback && |grants && accepted+7<trials) begin
     v.ids[20*slot+:20]=token_id[accepted+7];
     v.users[slot]=1;
   end
   `endif
   `endif
  endtask

  task run_phase(uvm_phase phase);
   string path;
   int group_size,stop,slot;
   int next_position[8];
   phase.raise_objection(this);
   if(!uvm_config_db#(virtual layer_if)::get(this,"","vif",v) || !$value$plusargs("GOLD=%s",path))
    `uvm_fatal("CFG","missing interface or reference path")
   fd=$fopen(path,"r"); if(!fd) `uvm_fatal("CFG","cannot open reference")
   if(!$value$plusargs("TRIALS=%d",trials)) trials=16;
   if(trials<1 || trials>`MAX_TRIALS) `uvm_fatal("CFG","unsupported trial count")
   perturb=$test$plusargs("CHECKER_FLIP"); wave=$test$plusargs("WAVE"); warm=$test$plusargs("WARM");
   slot_feedback=$test$plusargs("SLOT_FEEDBACK");
   feedback=$test$plusargs("FEEDBACK");
   if(feedback && (wave || !warm)) `uvm_fatal("CFG","feedback requires serial warm execution")
   load_cases();
   if($value$plusargs("SAMPLES=%s",path)) begin
    integer sf;sf=$fopen(path,"r");if(!sf) `uvm_fatal("FILE","missing sampler vectors")
    check_sampler=1;
    foreach(expected_id[i]) if(i<trials && $fscanf(sf,"%h %d",expected_id[i],expected_pos[i])!=2)
     `uvm_fatal("FILE","short sampler vectors")
    $fclose(sf);
   end
   `ifdef MULTI_CONTEXT
   if (!warm || !check_sampler || trials<8 || trials%8!=0)
     `uvm_fatal("CFG","multi-user run needs complete eight-slot rounds")
   reset_chip();
   `ifdef RETICLE
   for(int u=0;u<8;u++) v.ids[20*u+:20]=token_id[u];
   v.users='1;
   `endif
   fork
     begin
       for(int cyc=0;cyc<200000+trials*1000 && retired<trials;cyc++) tick();
       if(retired!=trials || accepted!=trials || peak_inflight<2)
         `uvm_fatal("MULTI_DRAIN","missing retirement or concurrent execution")
       repeat(4) tick();
     end
     `ifndef RETICLE
     begin
       // Keep the 16-entry CSR FIFO supplied without overflowing it.
       for(int t=0;t<trials;t++) begin
         while(t-accepted>=12) @(negedge v.clk);
         if(slot_feedback && t>=8) while(retired<=t-8) @(negedge v.clk);
         write_word('h0c,slot_id[t] | (expected_pos[t]<<4));
         if(slot_feedback && t>=8) write_word('h20,sampled_ids[t-8]);
         else write_word('h20,token_id[t]);
       end
     end
     `endif
     begin
       // Hold all host reads until a seventeenth result is backpressured.
       if($test$plusargs("STALL_EGRESS")) begin
         while(blocked_cycles<32) @(negedge v.clk);
         if(retired!=16) `uvm_fatal("FIFO_STALL","full FIFO did not stop retirement")
         $display("FIFO_STALL_CHECK retired=%0d blocked=%0d",retired,blocked_cycles);
       end
       for(int t=0;t<trials;t++) begin
         while(retired<=t) @(negedge v.clk);
         read_egress({12'd0,expected_id[t]});
       end
       read_egress(0);
     end
   join
   foreach(vec_count[l])
     if(vec_count[l]!=trials || wire_count[l]!=trials) `uvm_fatal("MISSING","layer did not finish")
   if(slot_feedback && peak_inflight>8) `uvm_fatal("FEEDBACK","more than one token per slot")
   $display("MULTI_RATE tokens=%0d peak=%0d first_latency=%0d retire_span=%0d elapsed=%0d",
            trials,peak_inflight,(first_retire-first_issue)/10,(last_retire-first_retire)/10,
            (last_retire-first_issue)/10+1);
   `else
   group_size=wave ? 8 : 1;
   for(int start=0;start<trials;start+=group_size) begin
    if(start==0 || !warm) reset_chip();
    stop=start+group_size>trials ? trials : start+group_size;
    `ifdef RETICLE
    for(int t=start;t<stop;t++) begin
     slot=slot_id[t];
     if(v.users[slot]) `uvm_fatal("CFG","duplicate user within a simultaneous burst")
     v.ids[20*slot+:20]=(feedback && t>0) ? previous_token : token_id[t]; v.users[slot]=1;
    end
    for(int cyc=0;cyc<(16000+trials*`NLAYERS) && retired<stop;cyc++) tick();
    `else
    for(int t=start;t<stop;t++) begin
     write_word('h0c,slot_id[t] | (warm ? (next_position[slot_id[t]]<<4) : 0));
     write_word('h20,(feedback && t>0) ? previous_token : token_id[t]); accepted++; next_position[slot_id[t]]++;
     for(int cyc=0;cyc<9000 && retired<=t;cyc++) tick();
     if(retired!=t+1) `uvm_fatal("TIMEOUT","missing output token")
    end
    `endif
    if(retired!=stop || accepted!=stop) `uvm_fatal("TIMEOUT","burst not drained")
    repeat(3) tick();
    if(check_sampler) begin
     for(int t=start;t<stop;t++) read_egress({12'b0,expected_id[t]});
     read_egress(0);
    end
    foreach(vec_count[l])
     if(vec_count[l]!=stop || wire_count[l]!=stop) `uvm_fatal("MISSING","layer did not finish")
   end
   `endif
   `ifdef RETICLE
   if(wave && peak_inflight<2) `uvm_fatal("OVERLAP","no overlapping tokens")
   `endif
   `uvm_info("TRAFFIC",$sformatf("accepted=%0d retired=%0d peak_inflight=%0d",accepted,retired,peak_inflight),UVM_LOW)
   foreach(vec_count[l]) `uvm_info("LAYER_COUNT",$sformatf("layer=%0d vec256=%0d flit128=%0d",l,vec_count[l],wire_count[l]),UVM_LOW)
   `uvm_info("NEW_UVM_PASS",$sformatf("layers=%0d tokens=%0d vector_bits=%0d flit_bits=%0d",`NLAYERS,trials,256*`NLAYERS*trials,128*`NLAYERS*trials),UVM_NONE)
   $fclose(fd);phase.drop_objection(this);
  endtask
 endclass
endpackage
module tb_layers;
 import uvm_pkg::*;import layer_tests::*;bit clk;always #5 clk=~clk;layer_if v(clk);
 `ifdef SERIAL_FRONT
 localparam bit INTERLEAVE=0;
 `else
 localparam bit INTERLEAVE=1;
 `endif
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
 `ifdef RETICLE
 taalas_hc1_32layer_reticle_top #(
 `ifndef TAALAS_FULL_ID
 .LEGACY_EMBED8(1),
 `endif
 .INTERLEAVE(INTERLEAVE), .KV_ECC_PIPELINE(KV_PIPELINE)) dut(.sampled_user_slot_o(v.sample_slot),.sampled_user_tok_pos_o(v.sample_pos),.usr_cfg_we_i(1'b0),.usr_cfg_slot_i('0),.usr_cfg_lora_rank_i('0),.usr_cfg_lora_alpha_i('0),.usr_cfg_hc2_mode_i(1'b0),.usr_cfg_kv_clear_i(1'b0),.usr_req_valid_i(v.users),.usr_req_ready_o(v.ready),.usr_req_tok_id_i(v.ids),.inter_token_cooldown_i('0),
 `else
 assign v.issue=dut.tok_in_valid && dut.tok_in_ready;
 assign v.issue_slot=dut.queued_slot;
 assign v.issue_pos=dut.queued_pos;
 assign v.issue_token=dut.tok_in_id;
 taalas_hc1_chip_top #(
 `ifndef TAALAS_FULL_ID
 .LEGACY_EMBED8(1),
 `endif
 .INTERLEAVE(INTERLEAVE), .KV_ECC_PIPELINE(KV_PIPELINE)) dut(.sampled_user_slot_o(v.sample_slot),.sampled_user_tok_pos_o(v.sample_pos),
 `endif
 .clk(clk),.rst_n(v.rst),.s_axi_awaddr(v.addr),.s_axi_awvalid(v.awvalid),.s_axi_awready(v.awready),.s_axi_wdata(v.data),.s_axi_wstrb(4'hf),.s_axi_wvalid(v.wvalid),.s_axi_wready(v.wready),.s_axi_bready(1'b1),.s_axi_bvalid(v.bvalid),.last_sampled_token_o(v.sample_id),.s_axi_araddr(v.araddr),.s_axi_arvalid(v.arvalid),.s_axi_arready(v.arready),.s_axi_rvalid(v.rvalid),.s_axi_rdata(v.rdata),.s_axi_rready(1'b1),
 .c2c_ext_en_i(1'b0),.c2c_tx_ready_i(1'b1),.c2c_rx_valid_i(1'b0),.c2c_rx_flit_i('0),.token_sampled_pulse_o(v.sampled));
 assign v.fifo_ready=dut.tok_out_ready;
 assign v.final_wait=dut.link_valid[`NLAYERS] && !dut.link_ready[`NLAYERS] && !dut.tok_out_ready;
 for(genvar l=0;l<`NLAYERS;l++) begin: probe
`ifdef TAALAS_KV_PIPELINE_TEST
    `include "kv_pipeline_probe.svh"
`endif
  `ifdef TORCH_STAGE_PROBE
  `define TILE_ROPE dut.gen_layer_tiles[l].u_layer_tile.u_rope_cordic
  `define TILE_FLASH dut.gen_layer_tiles[l].u_layer_tile.u_flash_attn
  // The trace contains only module boundary transactions, sampled before NBA.
  integer trace_fd, expected_fd, fixed_fd, exact_code, n_rope, n_flash, op, ordinal, code, allowance;
  integer signed actual;
  logic [1023:0] observed;
  bit replay;
  initial begin
    replay=$test$plusargs("TORCH_REPLAY");
    if (replay) begin
      expected_fd=$fopen($sformatf("expected_%02d.txt",l),"r");
      fixed_fd=$fopen($sformatf("fixed_%02d.txt",l),"r");
      if (!expected_fd || !fixed_fd) $fatal(1,"missing PyTorch results at layer %0d",l);
    end else begin
      trace_fd=$fopen($sformatf("stage_%02d.txt",l),"w");
      if (!trace_fd) $fatal(1,"cannot open stage trace");
    end
  end
  task automatic compare_stage(input int kind, seq_no, lanes, input logic [1023:0] word);
    if ($fscanf(expected_fd,"%d %d",op,ordinal)!=2 || op!=kind || ordinal!=seq_no)
      `uvm_fatal("TORCH_ORDER",$sformatf("layer=%0d kind=%0d event=%0d",l,kind,seq_no))
    for(int lane=0;lane<lanes;lane++) begin
      if ($fscanf(expected_fd,"%d %d",code,allowance)!=2)
        `uvm_fatal("TORCH_VECTOR","truncated lane row")
      if ($fscanf(fixed_fd,"%d",exact_code)!=1)
        `uvm_fatal("TORCH_VECTOR","truncated fixed-point row")
      actual=$signed(word[lane*16+:16]);
      if ($isunknown(word[lane*16+:16]) || actual!=exact_code || actual<code-allowance || actual>code+allowance)
        `uvm_fatal("TORCH_LANE",$sformatf("layer=%0d kind=%0d event=%0d lane=%0d ideal=%0d observed=%0d exact=%0d tolerance=%0d",l,kind,seq_no,lane,code,actual,exact_code,allowance))
    end
  endtask
  always @(posedge clk) if(v.rst) begin
    if(!replay) begin
      if (`TILE_ROPE.valid_i)
        $fdisplay(trace_fd,"R %0d %0d %0d %0d %0d %h",
          `TILE_ROPE.token_pos_i,`TILE_ROPE.pair_chunk_idx_i,`TILE_ROPE.ntk_scale_en_i,`TILE_ROPE.llama31_scale_mode_i,`TILE_ROPE.bypass_en_i,`TILE_ROPE.vec_in_i);
      if (`TILE_FLASH.kv_valid_i)
        $fdisplay(trace_fd,"F %0d %0d %0d %h %h %h",
          `TILE_FLASH.kv_last_i,`TILE_FLASH.scale_log2e_q8_8_i,`TILE_FLASH.log2e_scale_en_i,`TILE_FLASH.q_heads_i,`TILE_FLASH.k_shared_i,`TILE_FLASH.v_shared_i);
    end
    if(`TILE_ROPE.valid_o) begin
      observed=`TILE_ROPE.vec_out_o;
      if ($test$plusargs("ROPE_MUTATE") && l==`NLAYERS-1 && n_rope==0)
        observed[240]=~observed[240];
      if(replay) compare_stage(0,n_rope,16,observed);
      else $fdisplay(trace_fd,"O 0 %0d %h",n_rope,`TILE_ROPE.vec_out_o);
      n_rope++;
    end
    if(`TILE_FLASH.out_valid_o) begin
      observed=`TILE_FLASH.attn_out_o;
      if($test$plusargs("TORCH_MUTATE") && l==`NLAYERS-1 && n_flash==0) observed[1008]=~observed[1008];
      if(replay) compare_stage(1,n_flash,64,observed);
      else $fdisplay(trace_fd,"O 1 %0d %h",n_flash,observed);
      n_flash++;
    end
  end
  initial begin n_rope=0; n_flash=0; end
  final if (replay) $display("TORCH_COUNTS %0d %0d %0d",l,n_rope,n_flash);
  `undef TILE_FLASH
  `undef TILE_ROPE
  `endif
  `ifdef LONG_CONTEXT
  `include "long_context_probe.svh"
  `ifdef KV_SRAM_FAULTS
  `include "kv_sram_fault_probe.svh"
  `endif
  `endif
  assign v.done[l]=dut.tile_done_pulse[l];assign v.vec[l]=dut.tile_out_vec[l];
  assign v.wire_fire[l]=dut.gen_layer_tiles[l].u_layer_tile.noc_out_valid_o && dut.gen_layer_tiles[l].u_layer_tile.noc_out_ready_i;
  assign v.packet[l]=dut.gen_layer_tiles[l].u_layer_tile.noc_out_flit_o;
  assign v.x[l]=dut.gen_layer_tiles[l].u_layer_tile.res1_buf_q;
  assign v.n1[l]=dut.gen_layer_tiles[l].u_layer_tile.norm1_vec_q;
  assign v.qkv[l]=dut.gen_layer_tiles[l].u_layer_tile.qkv_vec_q;
  assign v.att[l]=dut.gen_layer_tiles[l].u_layer_tile.attn_vec_q;
  assign v.res[l]=dut.gen_layer_tiles[l].u_layer_tile.res2_buf_q;
  assign v.n2[l]=dut.gen_layer_tiles[l].u_layer_tile.norm2_vec_q;
  assign v.had[l]=dut.gen_layer_tiles[l].u_layer_tile.swiglu_had_vec;
 end
 initial begin uvm_config_db#(virtual layer_if)::set(null,"*","vif",v);run_test();end
endmodule
