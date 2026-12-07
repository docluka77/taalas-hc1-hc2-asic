// Stream rows in ascending vocabulary order, starting at zero. Each frame
// has 1..2**ID_WIDTH valid rows. Hold first/last with their row on valid.
// Scales share a binary point. A common positive activation scale cancels.
// The consumer accepts each valid output. Equal scores keep the lower ID.
module taalas_scaled_argmax #(parameter int ID_WIDTH=17) (
    input logic clk, rst_n, valid_i, first_i, last_i,
    input logic signed [31:0] dot_i,
    input logic [15:0] scale_i,
    output logic valid_o,
    output logic [ID_WIDTH-1:0] token_o,
    output logic signed [47:0] score_o
);
    logic product_valid, first_q, last_q;
    logic signed [47:0] product_q, best;
    logic [ID_WIDTH-1:0] next_id, winner;
    wire take = first_q || (product_q > best);
    wire [ID_WIDTH-1:0] row_id = first_q ? '0 : next_id;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            product_valid <= 0;
            valid_o <= 0;
            first_q <= 0;
            last_q <= 0;
            product_q <= 0;
            next_id <= 0;
            winner <= 0;
            best <= 0;
            token_o <= 0;
            score_o <= 0;
        end else begin
            product_valid <= valid_i;
            if (valid_i) begin
                product_q <= dot_i * $signed({1'b0,scale_i});
                first_q <= first_i;
                last_q <= last_i;
            end
            valid_o <= product_valid && last_q;
            if (product_valid) begin
                next_id <= row_id + 1'b1;
                if (take) begin
                    best <= product_q;
                    winner <= row_id;
                end
                if (last_q) begin
                    score_o <= take ? product_q : best;
                    token_o <= take ? row_id : winner;
                end
            end
        end
    end
endmodule
