// Zero-delay equivalence of the mapped SRAM boundary cells and bare IHP views.
// Exercise every address, masked writes, idle data retention and back-to-back reads.
`timescale 1ns/1ps
module tb_boundary;
    bit clk,en,we;
    logic [12:0] addr;
    logic [31:0] word;
    logic [15:0] mask;
    wire [31:0] plain32,padded32;
    wire [15:0] plain16,padded16;
    logic [31:0] expected32[8192];
    logic [15:0] expected16[4096];
    int checks;
    always #10 clk=~clk;
`define PORTS .A_CLK(clk),.A_MEN(en),.A_WEN(we),.A_REN(!we),.A_DLY(1'b1)
`define LARGE `PORTS,.A_ADDR(addr),.A_DIN(word)
`define SMALL `PORTS,.A_ADDR(addr[11:0]),.A_DIN(word[15:0]),.A_BM(mask), \
    .A_BIST_CLK(1'b0),.A_BIST_EN(1'b0),.A_BIST_MEN(1'b0),.A_BIST_WEN(1'b0), \
    .A_BIST_REN(1'b0),.A_BIST_ADDR(12'b0),.A_BIST_DIN(16'b0),.A_BIST_BM(16'b0)
    RM_IHPSG13_1P_8192x32_c4 raw32(`LARGE,.A_DOUT(plain32));
    isolated_RM_IHPSG13_1P_8192x32_c4 iso32(`LARGE,.A_DOUT(padded32));
    RM_IHPSG13_1P_4096x16_c3_bm_bist raw16(`SMALL,.A_DOUT(plain16));
    isolated_RM_IHPSG13_1P_4096x16_c3_bm_bist iso16(`SMALL,.A_DOUT(padded16));
    task automatic compare(input int i);
        if ({plain32,padded32,plain16,padded16}!==
            {expected32[i],expected32[i],expected16[i%4096],expected16[i%4096]})
            $fatal(1,"boundary mismatch at address %0d",i);
        checks++;
    endtask
    initial begin
        @(negedge clk);
        for (int pass=0;pass<2;pass++) begin
            for (int i=0;i<8192;i++) begin
                en=1; we=1; addr=13'(i); word=$urandom;
                mask=pass==0 ? 16'hffff : 16'($urandom);
                expected32[i]=word;
                expected16[i%4096]=(expected16[i%4096]&~mask)|(word[15:0]&mask);
                @(negedge clk);
            end
            for (int i=8191;i>=0;i--) begin
                en=1; we=0; addr=13'(i);
                @(negedge clk); compare(i);
                if (i%31==0) begin
                    en=0; addr=~addr;
                    @(negedge clk); compare(i);
                end
            end
        end
        $display("BOUNDARY_PASS checks=%0d",checks);
        $finish;
    end
endmodule
