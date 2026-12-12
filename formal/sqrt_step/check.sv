// For prefix X = r^2 + u and digit d, 4X+d = (2r)^2 + v.
// Show the DUT chooses the largest next root and preserves 0<=u'<=2r'.
// Starting at r=u=0 this implies floor(sqrt) for all 32 iterations.
module check(input logic clk,input logic [30:0] r,input logic [31:0] u,input logic [1:0] d);
    wire [31:0] result;
    wire [32:0] residue;
    wire [35:0] v=36'(u)*4+d;
    wire [35:0] delta=36'(r)*4+1;
    taalas_sqrt_step digit(r,u,d,result,residue);
    always @(posedge clk) begin
        assume(u<=2*32'(r));
        assert(result[31:1]==r);
        assert(result[0]==(v>=delta));
        assert(36'(residue)+(result[0]?delta:0)==v);
        assert(36'(residue)<=2*36'(result));
        cover(result=='1 && residue==33'h1fffffffe);
        cover(result==0 && u==0);
    end
endmodule
