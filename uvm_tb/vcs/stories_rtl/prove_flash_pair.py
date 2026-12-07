"""Prove all seven reused radix-four steps against the actual RTL bit decisions."""
import argparse
from pathlib import Path
import re
import subprocess


def harness():
    source=(Path(__file__).resolve().parents[3]/'rtl_v3/taalas_flash_decode_attention.sv').read_text()
    def extract(pattern):
        m=re.search(pattern,source,re.S)
        if not m:
            raise ValueError('Flash definition changed')
        return m[0]
    typedef=extract(r'typedef struct packed \{\s*logic \[49:0\] remainder;.*?\} division_t;')
    functions=[extract(r'function automatic division_t '+name+r'\(.*?endfunction')
               for name in ('divide_bits','next_pair')]
    return """module prove_pair #(parameter int INDEX=0)(
    input logic [49:0] rem_in, input logic [32:0] den,
    input logic [15:0] prefix, output logic bad);
    localparam int BITS_PER_STAGE=2;
""" + typedef+'\n'+'\n'.join(functions)+"""
    localparam int LOW=12-2*INDEX;
    wire [49:0] initial_trial={17'b0,den}<<12;
    wire [49:0] initial_triple=initial_trial+(initial_trial<<1);
    wire [49:0] trial=initial_trial>>(2*INDEX);
    wire [49:0] triple=initial_triple>>(2*INDEX);
    wire division_t serial=divide_bits({rem_in,16'b0},den,LOW+1);
    wire division_t parallel=next_pair({rem_in,prefix},trial,triple);
    assign bad=parallel.remainder!=serial.remainder ||
        parallel.quotient!={prefix[13:0],serial.quotient[LOW+:2]};
endmodule
"""


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('out',type=Path)
    ap.add_argument('--yosys',default='yosys')
    a=ap.parse_args()
    a.out.mkdir(parents=True,exist_ok=False)
    (a.out/'pair.sv').write_text(harness())
    for i in range(7):
        script=(f'read_slang --top prove_pair -GINDEX={i} pair.sv; '
                'prep -top prove_pair -flatten; sat -verify -prove bad 0 -show-inputs')
        log=a.out/f'pair{i}.log'
        with log.open('w') as out:
            subprocess.run([a.yosys,'-m','slang','-p',script],cwd=a.out,
                           stdout=out,stderr=subprocess.STDOUT,check=True,timeout=180)
        if 'SAT proof finished - no model found: SUCCESS!' not in log.read_text():
            raise ValueError('missing proof result')
        print('PROVED',i,flush=True)


if __name__=='__main__':
    main()
