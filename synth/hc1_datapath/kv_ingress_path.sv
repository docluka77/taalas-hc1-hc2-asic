/* Physical timing fixture for the deployed HC1 KV-read stage.
 * The Python driver taps the actual Flash registers on a copied source.
 */
module hc1_kv_ingress_path #(
    parameter int MAX_USERS = 8,
    parameter int CONTEXT_DEPTH = 1024,
    parameter int SCORE_TAP_WIDTH = 37,
    parameter bit PIPELINE_ECC = 1'b0,
    parameter bit ISOLATE_SCORE_INPUTS = 1'b1,
    localparam int SLOT_W = (MAX_USERS > 1) ? $clog2(MAX_USERS) : 1,
    localparam int ROWS = MAX_USERS * CONTEXT_DEPTH,
    localparam int ROW_W = (ROWS > 1) ? $clog2(ROWS) : 1
) (
    input  logic                       clk,
    input  logic                       rst_n,
    input  logic [SLOT_W-1:0]          slot_i,
    input  logic                       append_i,
    input  logic                       clear_i,
    input  logic [63:0]                key_i,
    input  logic [63:0]                value_i,
    input  logic [255:0]               query_i,
    output logic [SCORE_TAP_WIDTH-1:0] score_s1_o,
    output logic [255:0]               value_s1_o,
    output logic                       valid_s1_o,
    output logic                       sec_o,
    output logic                       ded_o
);
    logic req_valid, req_we, req_bank, resp_valid, kv_valid, kv_last;
    logic [ROW_W-1:0] req_row;
    logic [63:0] req_wdata, resp_k, resp_v;
    logic [127:0] k_deq, v_deq;
    logic [255:0] k_q88, v_q88;
    logic [127:0] flash_k, flash_v;
    logic flash_valid, flash_last;

    taalas_hc1_kv_ring #(.MAX_USERS(MAX_USERS), .CONTEXT_DEPTH(CONTEXT_DEPTH)) u_ring (
        .clk(clk), .rst_n(rst_n), .slot_id_i(slot_i), .append_i(append_i), .clear_i(clear_i),
        .key_i(key_i), .value_i(value_i),
        .req_valid_o(req_valid), .req_we_o(req_we), .req_bank_o(req_bank),
        .req_row_o(req_row), .req_wdata_o(req_wdata),
        .resp_valid_i(resp_valid), .resp_k_i(resp_k), .resp_v_i(resp_v),
        .kv_valid_o(kv_valid), .kv_last_o(kv_last), .k_dequant_o(k_deq), .v_dequant_o(v_deq)
    );

    taalas_kv_pair_sram #(.ROWS(ROWS)) u_pair (
        .clk(clk), .rst_n(rst_n),
        .req_valid_i(req_valid), .req_we_i(req_we), .req_bank_i(req_bank),
        .req_row_i(req_row), .req_wdata_i(req_wdata),
        .resp_valid_o(resp_valid), .resp_k_o(resp_k), .resp_v_o(resp_v),
        .sec_err_o(sec_o), .ded_err_o(ded_o)
    );

    if (PIPELINE_ECC) begin : gen_ecc_pipeline
        (* keep *) logic [127:0] ecc_stage_key, ecc_stage_value;
        hc1_kv_ecc_boundary u_boundary (
            .clk(clk), .rst_n(rst_n), .valid_i(kv_valid), .last_i(kv_last),
            .k_i(k_deq), .v_i(v_deq),
            .valid_o(flash_valid), .last_o(flash_last), .k_o(ecc_stage_key), .v_o(ecc_stage_value)
        );
        assign flash_k = ecc_stage_key;
        assign flash_v = ecc_stage_value;
    end else begin : gen_direct
        assign flash_valid = kv_valid;
        assign flash_last = kv_last;
        assign flash_k = k_deq;
        assign flash_v = v_deq;
    end

    for (genvar lane = 0; lane < 16; lane++) begin : gen_q88
        assign k_q88[16*lane+:16] = {{4{flash_k[8*lane+7]}}, flash_k[8*lane+:8], 4'b0};
        assign v_q88[16*lane+:16] = {{4{flash_v[8*lane+7]}}, flash_v[8*lane+:8], 4'b0};
    end

    taalas_flash_decode_attention #(
        .HEAD_DIM(16), .GQA_RATIO(4), .DATA_W(16), .ISOLATE_SCORE_INPUTS(ISOLATE_SCORE_INPUTS)
    ) u_flash (
        .clk(clk), .rst_n(rst_n), .start_seq_i(append_i), .kv_valid_i(flash_valid),
        .kv_last_i(flash_last), .q_heads_i({4{query_i}}),
        .k_shared_i(k_q88), .v_shared_i(v_q88), .scale_log2e_q8_8_i(16'd92),
        .log2e_scale_en_i(1'b0), .step_valid_o(), .out_valid_o(), .attn_out_o(),
        .max_score_o(), .denom_sum_o(),
        .audit_score_o(score_s1_o), .audit_value_o(value_s1_o), .audit_valid_o(valid_s1_o)
    );
endmodule


// Timing experiment register. It advances one complete K/V beat every cycle,
// with valid and last captured on the same edge as the data.
module hc1_kv_ecc_boundary (
    input logic clk, rst_n, valid_i, last_i,
    input logic [127:0] k_i, v_i,
    output logic valid_o, last_o,
    output logic [127:0] k_o, v_o
);
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_o <= 1'b0;
            last_o <= 1'b0;
            k_o <= '0;
            v_o <= '0;
        end else begin
            valid_o <= valid_i;
            last_o <= last_i;
            k_o <= k_i;
            v_o <= v_i;
        end
    end
endmodule
