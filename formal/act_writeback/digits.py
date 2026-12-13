"""Prove local identities, check compressor graph and emit an arithmetic miter."""
from pathlib import Path
import re,sys

s=Path('rtl_v3/taalas_flash_decode_attention.sv').read_text()
parts=s[s.index('    function automatic logic [23:0] booth_controls'):s.index('    function automatic logic [127:0] compress3')]
body=s[s.index('    function automatic logic [97:0] csa49'):s.index('    logic [23:0] controls_q')]
assert 'weighted_sum(prior_acc_q[h][d],value_q[d],factor_q[h][15],controls_q[h])' in s
# A CSA preserves the sum modulo 2**49. No duplicate or missing addends.
live={f'pp[{i}]' for i in range(8)}|{'OFFSET','top','acc','correction'}
for i,(a,b,terms) in enumerate(re.findall(r'\{s\[(\d+)\],c\[(\d+)\]\}=csa49\(([^()]+)\);',body)):
    assert a==b==str(i) and len(terms.split(','))==3
    for label in terms.split(','):
        live.remove(label)
    live.update({f's[{i}]',f'c[{i}]'})
assert live=={'s[9]','c[9]'} and 'return s[9]+c[9];' in body
assert "OFFSET=-49'h5555_0000;" in body and sum(65536<<(2*i) for i in range(8))==0x55550000
assert "top=high ? (49'(value)<<16) : 49'b0;" in body
assert "correction='0;" in body and 'for (int i=0;i<8;i++)' in body
for label in ('term','pp[i]','correction[2*i]'):
    assert body.count(label+'=')==1
checks="""
            begin
                logic [2:0] digit;
                logic signed [18:0] expected;
                digit={f,1'b0} >> (2*i);
                case (digit)
                1,2: expected=19'(value);
                3: expected=19'(value)<<<1;
                4: expected=-(19'(value)<<<1);
                5,6: expected=-19'(value);
                default: expected=0;
                endcase
                assert(pp[i]+(49'(correction[2*i])<<(2*i))==
                       (49'(expected+19'sd65536)<<(2*i)));
            end
"""
cut='            correction[2*i]=neg;'
assert cut in body
out=Path(sys.argv[1])
(out/'digits.sv').write_text("""module check(input logic [15:0] f, input logic signed [15:0] v,
    input logic [48:0] a,b,c, input logic head,input logic [1:0] high,
    input logic signed [7:0] low);
"""+parts+body.replace(cut,cut+checks)+"""
    wire [97:0] sc=csa49(a,b,c);
    always_comb begin
        logic [48:0] tmp;
        logic [1:0] q;
        tmp=weighted_sum(a,v,f[15],booth_controls(f));
        assert(sc[97:49]==(a^b^c));
        assert(sc[48:0]==(((a&b)|(a&c)|(b&c))<<1));
        q=head ? high : {2{low[7]}};
        assert({q,low}==(head ? {high,low} : 10'(low)));
    end
endmodule
""")
(out/'arith.sv').write_text("""module arith;
"""+parts+body+"""
    logic signed [48:0] acc;
    logic signed [15:0] value;
    logic [15:0] f;
    logic signed [48:0] refsum,got;
    initial begin
        for(int i=0;i<65536;i++) for(int j=0;j<5;j++) begin
            f=i;
            case(j)
                0:value=-32768;
                1:value=32767;
                2:value=-1;
                3:value=0;
                default:value=$urandom;
            endcase
            acc={$urandom,$urandom};
            refsum=acc+value*$signed({1'b0,f});
            got=weighted_sum(acc,value,f[15],booth_controls(f));
            if(got!==refsum || $isunknown(got)) $fatal(1,"F=%h V=%h got=%h expected=%h",f,value,got,refsum);
        end
        $display("WEIGHT_SUM_PASS 327680");
        $finish;
    end
endmodule
""")
