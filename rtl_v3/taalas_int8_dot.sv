// Signed INT8 dot product. Zero-pad the final beat. A signed INT32
// accumulator covers at most 131071 worst-case signed byte products.
// REGISTER_PRODUCTS adds one cycle of latency and preserves one beat/clock.
module taalas_int8_dot #(parameter int LANES=16, parameter bit REGISTER_PRODUCTS=0) (
    input logic clk, rst_n, valid_i, first_i, last_i,
    input logic [LANES*8-1:0] activations_i, weights_i,
    output logic valid_o,
    output logic signed [31:0] sum_o
);
    localparam int BEAT_WIDTH = 16 + $clog2(LANES);
    logic signed [15:0] products[LANES], terms[LANES];
    logic signed [BEAT_WIDTH-1:0] beat_sum;
    logic signed [31:0] accumulator, next_sum;
    logic take, first, last;
    for (genvar lane=0; lane<LANES; lane++) begin : lanes
        assign products[lane]=$signed(activations_i[lane*8+:8])*$signed(weights_i[lane*8+:8]);
        if (REGISTER_PRODUCTS) begin : piped
            // Stale data after reset is masked by take.
            always_ff @(posedge clk) if (valid_i) terms[lane]<=products[lane];
        end else begin : direct
            assign terms[lane]=products[lane];
        end
    end
    if (REGISTER_PRODUCTS) begin : control
        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                take<=0;
                first<=0;
                last<=0;
            end else begin
                take<=valid_i;
                first<=first_i;
                last<=last_i;
            end
        end
    end else begin : bypass
        assign take=valid_i;
        assign first=first_i;
        assign last=last_i;
    end
    always_comb begin
        beat_sum=0;
        for (int lane=0; lane<LANES; lane++) beat_sum+=BEAT_WIDTH'(terms[lane]);
    end
    assign next_sum=(first ? 32'sd0 : accumulator)+32'(beat_sum);
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            accumulator<=0;
            valid_o<=0;
            sum_o<=0;
        end else begin
            valid_o<=take && last;
            if (take) begin
                accumulator<=next_sum;
                if (last) sum_o<=next_sum;
            end
        end
    end
endmodule
