// Compare the recurrent ROOT data paths at the same register boundary.
// This excludes the upstream sum of squares and downstream reciprocal.
module root_slice(input logic clk,load,input logic [63:0] value,
                  output logic [31:0] root);
    logic [63:0] rad;
    logic [5:0] bitno;
    always_ff @(posedge clk) bitno<=load ? 31 : bitno-1'b1;
`ifdef ORIGINAL
    wire [31:0] trial=root | (32'b1<<bitno);
    wire [63:0] squared=trial*trial;
    always_ff @(posedge clk) begin
        if(load) begin root<=0;rad<=value;end
        else if(squared<=rad) root<=trial;
    end
`else
    wire [31:0] result;
    wire [32:0] residue;
    logic [32:0] rem;
    taalas_sqrt_step digit(root[30:0],rem[31:0],rad[63:62],result,residue);
    always_ff @(posedge clk) begin
        if(load) begin rem<=0;root<=0;rad<=value;end
        else begin root<=result;rem<=residue;rad<={rad[61:0],2'b0};end
    end
`endif
endmodule
