// Generated once per physical tile by tb_layers. All reference data comes
// from the host token stream, including each K/V word in the retained history.
`define LONG_TILE dut.gen_layer_tiles[l].u_layer_tile
`ifdef MULTI_CONTEXT
localparam int USERS = 8;
`else
localparam int USERS = 1;
`endif
integer position, owner;
integer stage_fd, rope_in_count=0, rope_out_count=0, flash_count=0, beats=0, total_beats=0;
integer read_rows=0, write_rows=0;
integer step_count=0, rope_peak=0, flash_peak=0, index_read;
string stage_path;
logic [255:0] qkv_expected, rotated, ideal_r, tol_r, key_word, value_word, attention, ideal_a, tol_a;
logic [255:0] key_history[`MAX_TRIALS], value_history[`MAX_TRIALS];
initial begin
  if (!$value$plusargs("STAGES=%s",stage_path)) $fatal(1,"missing stage vector directory");
  stage_fd=$fopen($sformatf("%s/layer_%02d.hex",stage_path,l),"r");
  if (!stage_fd) $fatal(1,"missing layer %0d stage vectors",l);
end
task automatic check_long_lane(input bit is_flash,input int ordinal,lane_no,
    input logic [15:0] observed, native_code, math_code, limit);
  int delta;
  delta=int'($signed(observed))-int'($signed(math_code));
  if(delta<0) delta=-delta;
  if(observed!==native_code || $isunknown(observed) || delta>int'(limit))
    `uvm_fatal("LONG_LANE",$sformatf("layer=%0d flash=%b token=%0d lane=%0d observed=%h fixed=%h ideal=%h limit=%d",l,is_flash,ordinal,lane_no,observed,native_code,math_code,limit))
  if(is_flash && delta>flash_peak) flash_peak=delta;
  if(!is_flash && delta>rope_peak) rope_peak=delta;
endtask
always @(posedge clk) if(v.rst) begin
  if ($isunknown({`LONG_TILE.rope_in_valid,`LONG_TILE.rope_out_valid,`LONG_TILE.kv_valid,`LONG_TILE.flash_step_valid,`LONG_TILE.flash_out_valid}))
    `uvm_fatal("LONG_X","unknown stage control")
  if (`LONG_TILE.rope_in_valid) begin
    if ($fscanf(stage_fd,"%d %h %h %h %h %h %h %h %h %h",index_read,qkv_expected,rotated,ideal_r,tol_r,key_word,value_word,attention,ideal_a,tol_a)!=10 ||
        index_read!=rope_in_count || rope_in_count!=flash_count || index_read>=`MAX_TRIALS)
      `uvm_fatal("LONG_ORDER","missing, overlapping or extra tile transaction")
    position=index_read/USERS;
    owner=USERS==1 ? 7 : index_read%USERS;
    if (`LONG_TILE.slot_id_i!==3'(owner) || `LONG_TILE.u_rope_cordic.token_pos_i!==17'(position) || `LONG_TILE.qkv_vec_q!==qkv_expected)
      `uvm_fatal("LONG_INPUT",$sformatf("layer=%0d token=%0d RoPE position or input differs",l,index_read))
    key_history[index_read]=key_word; value_history[index_read]=value_word;
    rope_in_count++;
  end
  if (`LONG_TILE.rope_out_valid) begin
    if(rope_out_count+1!=rope_in_count) `uvm_fatal("LONG_ORDER","RoPE output order")
    for(int i=0;i<16;i++)
      check_long_lane(0,rope_out_count,i,`LONG_TILE.rope_out_vec[16*i+:16],rotated[16*i+:16],ideal_r[16*i+:16],tol_r[16*i+:16]);
    rope_out_count++;
  end
  // Check the physical SRAM port as well as the dequantized KV vectors.
  // Slot 7 exercises all high slot address bits even for the first token.
  if (`LONG_TILE.sram_req_valid) begin
    if (`LONG_TILE.slot_id_i!==3'(owner) ||
        int'($unsigned(`LONG_TILE.u_sram_macro.req_row_i)) !==
        owner*`LONG_TILE.KV_CONTEXT_DEPTH+(`LONG_TILE.sram_req_we ? position : read_rows) ||
        `LONG_TILE.u_sram_macro.req_we_i!==`LONG_TILE.sram_req_we ||
        `LONG_TILE.u_sram_macro.req_bank_i!==4'(`LONG_TILE.sram_req_we ? write_rows : 0))
      `uvm_fatal("LONG_SRAM",$sformatf("layer=%0d token=%0d physical SRAM row=%0d writes=%0d reads=%0d",l,flash_count,`LONG_TILE.u_sram_macro.req_row_i,write_rows,read_rows))
    if (`LONG_TILE.sram_req_we) write_rows++;
    else read_rows++;
  end
  if (`LONG_TILE.kv_valid) begin
    if (beats>position || rope_out_count!=flash_count+1 ||
        `LONG_TILE.u_flash_attn.q_heads_i!=={4{rotated}} ||
        `LONG_TILE.k_shared_q88!==key_history[beats*USERS+index_read%USERS] || `LONG_TILE.v_shared_q88!==value_history[beats*USERS+index_read%USERS] ||
        `LONG_TILE.kv_last!==(beats==position))
      `uvm_fatal("LONG_KV",$sformatf("layer=%0d token=%0d history=%0d",l,flash_count,beats))
    beats++; total_beats++;
  end
  if (`LONG_TILE.flash_step_valid) step_count++;
  if (`LONG_TILE.flash_out_valid) begin
    if(beats!=position+1 || step_count!=beats || read_rows!=beats || write_rows!=2) `uvm_fatal("LONG_LENGTH","KV or step count mismatch")
    for(int i=0;i<64;i++)
      check_long_lane(1,flash_count,i,`LONG_TILE.flash_attn_out[16*i+:16],
                      attention[16*(i%16)+:16],ideal_a[16*(i%16)+:16],tol_a[16*(i%16)+:16]);
    flash_count++; beats=0; step_count=0; read_rows=0; write_rows=0;
    if(l==`NLAYERS-1 && (flash_count%64==0 || flash_count==513)) begin
      $display("LONG_PROGRESS tokens=%0d history_beats=%0d",flash_count,total_beats);
      $fflush();
    end
  end
end
final begin
  $display("LONG_COUNTS %0d %0d %0d %0d %0d %0d %0d",l,rope_in_count,rope_out_count,flash_count,total_beats,rope_peak,flash_peak);
  $fclose(stage_fd);
end
`ifdef MULTI_CONTEXT
integer previews=0, hits=0, overlap=0, last_age=0, full_windows=0, window_work=0;
always @(posedge clk) if (v.rst) begin
  if (`LONG_TILE.preview_start) previews++;
  if (`LONG_TILE.noc_loc_rx_valid && `LONG_TILE.noc_loc_rx_ready && `LONG_TILE.preview_hit) hits++;
  if (`LONG_TILE.kv_valid && `LONG_TILE.kv_last) begin
    last_age=1;
    window_work=0;
  end else if (last_age!=0) begin
    // Edges t+3 through t+10 are the eight extra divider cycles.
    if (last_age>=3 && last_age<=10 &&
        (`LONG_TILE.preview_start || (`LONG_TILE.preview_pending_q && `LONG_TILE.norm1_busy))) begin
      overlap++;
      window_work++;
    end
    if (last_age==10) begin
      if (window_work==8) full_windows++;
      last_age=0;
    end else last_age++;
  end
end
final $display("INTERLEAVE_COUNTS %0d %0d %0d %0d %0d",l,previews,hits,overlap,full_windows);
`endif
`undef LONG_TILE
