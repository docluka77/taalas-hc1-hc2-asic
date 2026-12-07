// Row-major signed INT8 classifier. Stream ceil(HIDDEN/16) beats per row,
// padding the final beat with zeros. Repeat the activation for each row.
// Supply the unsigned row scale on its final beat. All scales share a
// binary point. The output consumer must accept every valid pulse.
// The final input beat is followed by one cycle to the row dot and three
// cycles to the winning token. The next frame can start immediately.
// Reset discards any partial frame. Consecutive frames need no idle cycle.
module taalas_vocab_projection #(
    parameter int HIDDEN=4096, VOCAB=128256,
    parameter int ID_WIDTH=(VOCAB>1 ? $clog2(VOCAB) : 1)
) (
    input logic clk, rst_n, valid_i,
    input logic [127:0] activation_i, weight_i,
    input logic [15:0] scale_i,
    output logic row_valid_o,
    output logic signed [31:0] dot_o,
    output logic valid_o,
    output logic [ID_WIDTH-1:0] token_o,
    output logic signed [47:0] score_o
);
    localparam int BEATS=(HIDDEN+15)/16;
    localparam int BW=BEATS>1 ? $clog2(BEATS) : 1;
    logic [BW-1:0] beat;
    logic [ID_WIDTH-1:0] row_idx;
    logic first_q, last_q;
    logic [15:0] scale_q;
    wire last_beat = beat==BW'(BEATS-1);
    wire last_row = row_idx==ID_WIDTH'(VOCAB-1);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            row_idx <= 0;
            beat <= 0;
            first_q <= 0;
            last_q <= 0;
            scale_q <= 0;
        end else if (valid_i) begin
            beat <= last_beat ? '0 : beat + 1'b1;
            if (last_beat) begin
                row_idx <= last_row ? '0 : row_idx + 1'b1;
                first_q <= row_idx==0;
                last_q <= last_row;
                scale_q <= scale_i;
            end
        end
    end
    logic first_dot, last_dot;
    logic [15:0] scale_dot;
    // Align row metadata with the registered product stage, including
    // single-beat rows, bubbles and back-to-back frames.
    always_ff @(posedge clk) begin
        first_dot <= first_q;
        last_dot <= last_q;
        scale_dot <= scale_q;
    end
    taalas_int8_dot #(.REGISTER_PRODUCTS(1)) dot(.clk(clk),.rst_n(rst_n),.valid_i(valid_i),
        .first_i(beat==0),.last_i(last_beat),.activations_i(activation_i),
        .weights_i(weight_i),.valid_o(row_valid_o),.sum_o(dot_o));
    taalas_scaled_argmax #(.ID_WIDTH(ID_WIDTH)) ranker(
        .clk(clk),.rst_n(rst_n),.valid_i(row_valid_o),.first_i(first_dot),
        .last_i(last_dot),.dot_i(dot_o),.scale_i(scale_dot),
        .valid_o(valid_o),.token_o(token_o),.score_o(score_o));
endmodule
