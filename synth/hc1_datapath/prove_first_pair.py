"""Prove the Flash leading two quotient bits and remainder for all legal inputs."""
import argparse
from pathlib import Path
import re
import subprocess

from compare import REPO, run

RTL = 'rtl_v3/taalas_flash_decode_attention.sv'


def function(source,name):
    match=re.search(r'    function automatic division_t '+name+r'\(.*?    endfunction',source,re.S)
    if match is None:
        raise ValueError(name)
    return match[0]


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--out',type=Path,required=True)
    p.add_argument('--yosys',default='yosys')
    p.add_argument('--before',default='6b8bdf74c401b54ad703b354c494f9c6dd59139b')
    a=p.parse_args()
    old=subprocess.check_output(['git','show',a.before+':'+RTL],cwd=REPO,text=True)
    now=(REPO/RTL).read_text()
    a.out.mkdir(parents=True,exist_ok=False)
    text="""module quotient_pair_proof(
input logic signed [48:0] numerator,
input logic [32:0] denominator,
output logic equivalent
);
localparam int BITS_PER_STAGE = 2;
typedef struct packed {
    logic [49:0] remainder;
    logic [15:0] quotient;
} division_t;
"""
    text+='\n'.join(function(src,name) for src,name in [(old,'begin_division'),(old,'divide_bits'),(now,'first_pair')])
    text+="""
assign equivalent = (denominator == 0) ||
    (divide_bits(begin_division(numerator,denominator),denominator,15)==first_pair(numerator,denominator));
endmodule
"""
    (a.out/'proof.sv').write_text(text)
    (a.out/'proof.ys').write_text("""read_slang --top quotient_pair_proof proof.sv
prep -top quotient_pair_proof
sat -verify -timeout 50 -prove equivalent 1 -show-inputs -show-outputs
""")
    run([a.yosys,'-m','slang','-s','proof.ys'],a.out,'proof.log')


if __name__=='__main__':
    main()
