// Exercise both weight layouts with identical lanes, including disabled
// edges on which every input may change. The reference sums in 64 bits.
module tb_mac_groups;
    bit clk, enable, wide;
    logic [511:0] x;
    logic [127:0] lo;
    logic [31:0] hi;
    wire signed [47:0] narrow, mixed;
    taalas_stories_mac #(.B(8)) m8(clk,enable,x,lo,hi,1'b0,narrow);
    taalas_stories_mac #(.B(10)) m10(clk,enable,x,lo,hi,wide,mixed);
    longint expected8, expected10;
    int holds;
    initial begin
        for (int t=0;t<4096;t++) begin
            enable=t<32 || (t%13>=5 && $urandom_range(3)!=0);
            wide=t[0];
            if (enable) begin
                expected8=0;
                expected10=0;
            end else holds++;
            for (int i=0;i<16;i++) begin
                longint a,w8,w10;
                x[32*i+:32]=t<32 ? (t[1] ? 32'h80000000 : 32'h7fffffff) : $urandom;
                lo[8*i+:8]=t<32 ? (t[2] ? 8'h80 : (t[3] ? 8'hff : 8'h00)) : 8'($urandom);
                hi[2*i+:2]=t<32 ? (t[4] ? 2'b10 : 2'b01) : 2'($urandom);
                a=$signed(x[32*i+:32]);
                w8=$signed(lo[8*i+:8]);
                w10=$signed({hi[2*i+:2],lo[8*i+:8]});
                if (enable) begin
                    expected8+=a*w8;
                    expected10+=a*(wide ? w10 : w8);
                end
            end
            #1 clk=1;
            #1;
            if ($signed(narrow)!==expected8 || $signed(mixed)!==expected10)
                $fatal(1,"beat %0d enable %b got %0d/%0d expected %0d/%0d",
                       t,enable,narrow,mixed,expected8,expected10);
            clk=0;
        end
        if (holds<1000) $fatal(1,"insufficient stalled beats");
        $display("MAC_GROUPS_PASS beats=4096 held=%0d",holds);
        $finish;
    end
endmodule
