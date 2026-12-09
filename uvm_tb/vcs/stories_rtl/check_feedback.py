"""Check the Stories single-sequence numerator independently of model traffic."""
import argparse
from itertools import product
from pathlib import Path
import random
import subprocess

ROOT = Path(__file__).resolve().parents[3]


def logic():
    text = (ROOT/'rtl_v3/taalas_flash_decode_attention.sv').read_text()
    helpers = text[text.index('function automatic logic [23:0] booth_controls'):
                   text.index('logic [23:0] controls_q')]
    start = text.index('logic signed [32:0] weighted_value')
    body = text[start:text.index('end else begin',start)]
    for old,new in [('controls_q[h]','booth_controls(factor)'),('prior_acc_q[h][d]','acc'),('factor_q[h]','factor'),
                    ('value_q[d]','value'),('rescale_q[h]','rescale'),
                    ('next_acc_d[h][d]','actual')]:
        body = body.replace(old,new)
    return helpers,body


def vectors():
    extrema = [-(1<<48),-(1<<48)+1,-32769,-16384,-1,0,1,16383,16384,32767,(1<<48)-1]
    yield from product(extrema,[-32768,-1,0,1,32767],[0,1,16383,16384,32767,32768,65535],[0,1])
    for factor in range(65536):
        yield extrema[factor % len(extrema)], -32768 if factor & 1 else 32767, factor, 1
    rng = random.Random(421)
    for _ in range(100000):
        yield rng.randrange(-(1<<48),1<<48),rng.randrange(-32768,32768),rng.getrandbits(16),rng.getrandbits(1)


def main(out):
    out.mkdir(parents=True,exist_ok=False)
    count = 0
    with (out/'vectors.hex').open('w') as f:
        for acc,value,factor,rescale in vectors():
            ref = ((acc*factor+16384)//32768 + value*32768 if rescale else acc+value*factor)
            print(*(format(v % (1<<n),'x') for v,n in
                    [(acc,49),(value,16),(factor,16),(rescale,1),(ref,49)]),file=f)
            count += 1
    helpers,body = logic()
    (out/'check.sv').write_text('''module check_feedback;
    logic signed [48:0] acc,actual,expected;
    logic signed [15:0] value;
    logic [15:0] factor;
    logic rescale;
    integer fd,n;
''' + helpers + '''
    always_comb begin
''' + body + f'''
    end
    initial begin
        fd=$fopen("vectors.hex","r");
        for (n=0;n<{count};n=n+1) begin
            if ($fscanf(fd,"%h %h %h %h %h",acc,value,factor,rescale,expected)!=5)
                $fatal(1,"missing vector %d",n);
            #1;
            if (actual!==expected) $fatal(1,"vector %d actual %h expected %h",n,actual,expected);
        end
        $display("FEEDBACK_PASS %0d",n);
        $finish;
    end
endmodule
''')
    with (out/'compile.log').open('w') as log:
        subprocess.run(['vcs','-full64','-sverilog','-cc','gcc','-cpp','g++',
                        '-top','check_feedback','check.sv'],cwd=out,stdout=log,stderr=subprocess.STDOUT,check=True)
    with (out/'sim.log').open('w') as log:
        subprocess.run(['./simv'],cwd=out,stdout=log,stderr=subprocess.STDOUT,check=True)
    if f'FEEDBACK_PASS {count}' not in (out/'sim.log').read_text().splitlines():
        raise ValueError('incomplete run')
    print('FEEDBACK_PASS',count)


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('out',type=Path)
    main(p.parse_args().out.resolve())
