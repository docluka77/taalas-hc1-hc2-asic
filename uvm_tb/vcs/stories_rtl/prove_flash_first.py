"""Prove the RTL first radix-four pair for every signed numerator and unsigned denominator."""
import argparse
from pathlib import Path
import re
import subprocess


def harness():
    src = (Path(__file__).resolve().parents[3] /
           'rtl_v3/taalas_flash_decode_attention.sv').read_text()
    patterns = [r'typedef struct packed \{\s*logic \[49:0\] remainder;.*?\} division_t;',
                r'function automatic logic \[50:0\] trial_sum\(.*?endfunction',
                r'function automatic division_t first_pair\(.*?endfunction']
    body = '\n'.join(re.search(p, src, re.S)[0] for p in patterns)
    return """module prove_first(input logic signed [48:0] n, input logic [32:0] d,
        output logic bad);
""" + body + """
    // Use a wider signed dividend and the original descending threshold search.
    wire signed [52:0] a = {{4{n[48]}},n};
    wire signed [52:0] den = {20'b0,d};
    wire signed [52:0] step = den <<< 14;
    wire signed [52:0] b = a + (den >>> 1) + (step <<< 1);
    wire signed [52:0] t1 = b - step;
    wire signed [52:0] t2 = b - (step <<< 1);
    wire signed [52:0] t3 = t2 - step;
    wire [65:0] expected = !t3[52] ? {t3[49:0],16'hc000} :
                           !t2[52] ? {t2[49:0],16'h8000} :
                           !t1[52] ? {t1[49:0],16'h4000} :
                           !b[52] ? {b[49:0],16'h0000} : 66'b0;
    assign bad = first_pair(n,d) != expected;
endmodule
"""


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('out', type=Path)
    ap.add_argument('--yosys', default='yosys')
    a = ap.parse_args()
    a.out.mkdir(parents=True, exist_ok=False)
    (a.out/'first.sv').write_text(harness())
    script = ('read_slang --top prove_first first.sv; prep -top prove_first -flatten; '
              'sat -verify -prove bad 0 -show-inputs')
    log = a.out/'first.log'
    with log.open('w') as out:
        subprocess.run([a.yosys, '-m', 'slang', '-p', script], cwd=a.out,
                       stdout=out, stderr=subprocess.STDOUT, check=True, timeout=240)
    if 'SAT proof finished - no model found: SUCCESS!' not in log.read_text():
        raise ValueError('missing proof result')
    print('PROVED first_pair')


if __name__ == '__main__':
    main()
