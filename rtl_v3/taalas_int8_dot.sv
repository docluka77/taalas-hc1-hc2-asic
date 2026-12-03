// Signed INT8 dot-product kernel used by the programmable model binding.
// The caller provides zero padding in the final beat. The accumulator
// covers up to 131071 worst-case signed INT8 products without overflow.
module taalas_int8_dot #(parameter int LANES=16) (
    input logic clk, rst_n, valid_i, first_i, last_i,
    input logic [LANES*8-1:0] activations_i, weights_i,
    output logic valid_o,
    output logic signed [31:0] sum_o
);
    logic signed [15:0] products[LANES];
    logic signed [31:0] beat_sum, accumulator, next_sum;
    for (genvar lane=0; lane<LANES; lane++) begin : lanes
        assign products[lane]=$signed(activations_i[lane*8+:8])*$signed(weights_i[lane*8+:8]);
    end
    always_comb begin
        beat_sum=0;
        for (int lane=0; lane<LANES; lane++) beat_sum+=32'(products[lane]);
    end
    assign next_sum=(first_i ? 32'sd0 : accumulator)+beat_sum;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            accumulator<=0;
            valid_o<=0;
            sum_o<=0;
        end else begin
            valid_o<=valid_i && last_i;
            if (valid_i) begin
                accumulator<=next_sum;
                if (last_i) sum_o<=next_sum;
            end
        end
    end
endmodule
