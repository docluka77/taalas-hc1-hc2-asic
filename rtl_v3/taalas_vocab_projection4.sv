// Four contiguous vocabulary shards. Each valid beat broadcasts the same
// activation to four independent rows. Bank b owns [b*ROWS,(b+1)*ROWS).
// Two registered comparisons preserve the earliest ID on ties, including
// when the common winning score is negative. No partial final shard.
module taalas_vocab_projection4 #(
    parameter int HIDDEN=4096, ROWS=32064,
    parameter int ID_WIDTH=$clog2(4*ROWS)
) (
    input logic clk, rst_n, valid_i,
    input logic [127:0] activation_i,
    input logic [511:0] weight_i,
    input logic [63:0] scale_i,
    output logic row_valid_o,
    output logic [127:0] dots_o,
    output logic valid_o,
    output logic [ID_WIDTH-1:0] token_o,
    output logic signed [47:0] score_o
);
    localparam int LW=ROWS>1 ? $clog2(ROWS) : 1;
    logic [3:0] row_valid, done;
    logic [ID_WIDTH-1:0] id[4], pair_id[2];
    logic signed [47:0] score[4], pair_score[2];
    logic pair_valid;
    assign row_valid_o = &row_valid;
    for (genvar b=0; b<4; b++) begin : banks
        logic [LW-1:0] local_id;
        taalas_vocab_projection #(.HIDDEN(HIDDEN),.VOCAB(ROWS)) head(
            .clk(clk),.rst_n(rst_n),.valid_i(valid_i),.activation_i(activation_i),
            .weight_i(weight_i[b*128+:128]),.scale_i(scale_i[b*16+:16]),
            .row_valid_o(row_valid[b]),.dot_o(dots_o[b*32+:32]),.valid_o(done[b]),
            .token_o(local_id),.score_o(score[b]));
        assign id[b]=ID_WIDTH'(b*ROWS)+ID_WIDTH'(local_id);
    end
    for (genvar p=0; p<2; p++) begin : pairs
        wire right = $signed(score[2*p+1]) > $signed(score[2*p]);
        always_ff @(posedge clk) if (&done) begin
            pair_id[p] <= right ? id[2*p+1] : id[2*p];
            pair_score[p] <= right ? score[2*p+1] : score[2*p];
        end
    end
    wire upper = $signed(pair_score[1]) > $signed(pair_score[0]);
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pair_valid <= 0;
            valid_o <= 0;
            token_o <= 0;
            score_o <= 0;
        end else begin
            pair_valid <= &done;
            valid_o <= pair_valid;
            if (pair_valid) begin
                token_o <= upper ? pair_id[1] : pair_id[0];
                score_o <= upper ? pair_score[1] : pair_score[0];
            end
        end
    end
endmodule
