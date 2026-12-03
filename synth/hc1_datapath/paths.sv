// Top-level port bindings match M8 and M9 in taalas_hc1_layer_tile.
// Only layer-visible outputs are kept. This lets synthesis merge the four
// copies of the same query and remove the three unused Flash result heads.
module hc1_rope_path(
    input logic clk,rst_n,valid_i,ntk_scale_en_i,
    input logic [11:0] position,
    input logic [255:0] vector_i,
    output logic valid_o, output logic [255:0] vector_o);
  taalas_rope_cordic_unit #(.HEAD_DIM(16),.PAIR_LANES(8),.DATA_W(16),
      .TRIG_W(16),.THETA_BASE(500000),.SCALE_FACTOR_X8(8)) u(
      .clk(clk),.rst_n(rst_n),.valid_i(valid_i),.is_key_i(1'b0),.head_id_i(6'd0),
      .pair_chunk_idx_i(3'd0),.token_pos_i({5'b0,position}),.ntk_scale_en_i(ntk_scale_en_i),
      .bypass_en_i(1'b0),.llama31_scale_mode_i(2'b0),.vec_in_i(vector_i),
      .valid_o(valid_o),.vec_out_o(vector_o));
endmodule

module hc1_flash_path(
    input logic clk,rst_n,start_seq_i,kv_valid_i,kv_last_i,
    input logic [255:0] q, input logic [127:0] k_byte,v_byte,
    output logic valid_o, output logic [255:0] y);
  wire [255:0] k,v;
  wire [1023:0] all_heads;
  for(genvar lane=0;lane<16;lane++) begin
    assign k[16*lane+:16]={{4{k_byte[8*lane+7]}}, k_byte[8*lane+:8],4'b0};
    assign v[16*lane+:16]={{4{v_byte[8*lane+7]}}, v_byte[8*lane+:8],4'b0};
  end
  taalas_flash_decode_attention #(.HEAD_DIM(16),.GQA_RATIO(4),.DATA_W(16)) u(
      .clk(clk),.rst_n(rst_n),.start_seq_i(start_seq_i),.kv_valid_i(kv_valid_i),
      .kv_last_i(kv_last_i),.q_heads_i({4{q}}),.k_shared_i(k),.v_shared_i(v),
      .scale_log2e_q8_8_i(16'd92),.log2e_scale_en_i(1'b0),.out_valid_o(valid_o),.attn_out_o(all_heads));
  assign y=all_heads[255:0];
endmodule
