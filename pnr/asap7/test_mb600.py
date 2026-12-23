"""Lightweight negative controls. Only private copies of small reports are changed."""
import contextlib
import json
from pathlib import Path
import shutil
import sys
import tempfile

from check_mb600 import annotation, paths, probe
from post_activity import convert
from post_evidence import audit_fm
from run_stages import require


def test(post, work):
    passed = []

    def reject(name, fn, *args):
        try:
            fn(*args)
        except (RuntimeError, ValueError):
            passed.append(name)
            return
        raise RuntimeError('Accepted '+name)

    def corrupt(target, old, new):
        text = target.read_text()
        require(old in text, 'Fixture drift')
        target.write_text(text.replace(old,new,1))

    src = post/'gls_ss'
    for name in ('run.log','status','compile.log','sdfAnnotateInfo'):
        shutil.copyfile(src/name, work/name)
    mapping = json.loads((src/'mapping.json').read_text())
    mapping['iopath'] = (src/'vcs.sdf').read_text().count('(IOPATH ')
    a = annotation(work,False,mapping)
    require('DRTZ' in a['compile_warnings'], 'Expected the 100fs fixture')
    reject('100fs warnings at 1fs',annotation,work,True,mapping)
    for key in ['INTERCONNECT(MIPD)','RECREM','Negative Tchecks','Timing Checks']:
        path = work/'sdfAnnotateInfo'
        corrupt(path,key,'DROPPED')
        reject('missing '+key,annotation,work,False,mapping)
        shutil.copyfile(src/path.name,path)
    with (work/'compile.log').open('a') as log:
        log.write('\nWarning-[SDFCOM_CFTC] example\n')
    reject('lost timing condition',annotation,work,False,mapping)
    reject('recovery mistaken for removal',probe,post/'gls_tt',True)
    reject('removal mistaken for recovery',probe,post/'probe_tt',False)
    shutil.copyfile(post/'fm_merge/fm.log',work/'fm.log')
    corrupt(work/'fm.log','247 Passing compare points','246 Passing compare points')
    reject('incomplete equivalence',audit_fm,work,'mbist',247)
    shutil.copyfile(post/'sta_ss/min.rpt',work/'min.rpt')
    corrupt(work/'min.rpt','removal check','ordinary check')
    reject('missing removal',paths,work,'min')
    # Deliberately collide under case folding, including a mixed-case X bit.
    vcd = work/'keys.vcd'
    vcd.write_text("""$timescale 100fs $end
$scope module tb_mbist_post $end
$scope module dut $end
$var wire 1 ! clk_i $end
$var wire 2 A upper [1:0] $end
$var wire 2 a lower [1:0] $end
$upscope $end
$upscope $end
$enddefinitions $end
#0
0!
b01 A
b10 a
#3000
1!
b11 A
bX0 a
#6000
0!
""")
    with contextlib.redirect_stdout(sys.stderr):
        convert(vcd,work,'mbist')
    require('upper[1]\t1.0\t0.5\n' in (work/'activity.tsv').read_text() and
            json.loads((work/'unknown.json').read_text()) == {'lower[1]':3000}, 'Case folding')
    return passed+['case-sensitive VCD keys']


if __name__ == '__main__':
    p = Path(sys.argv[1]).resolve(strict=True)
    with tempfile.TemporaryDirectory(dir=p) as scratch:
        print(json.dumps(test(p,Path(scratch))))
