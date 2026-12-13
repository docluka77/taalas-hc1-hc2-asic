"""Reprogram a compiled decoder in random address order and compare the complete smoke trace."""
import argparse
import json
from pathlib import Path
import random
import subprocess

from check import check_uvm, require
from receipt import digest


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('build',type=Path)
    ap.add_argument('out',type=Path)
    a=ap.parse_args()
    source=a.build.resolve(strict=True)
    root=a.out.resolve()
    root.mkdir(parents=True,exist_ok=False)
    image=(source/'image.txt').read_bytes().splitlines(keepends=True)
    random.Random(8821).shuffle(image)
    (root/'image.txt').write_bytes(b''.join(image))
    (root/'smoke.txt').write_bytes((source/'smoke.txt').read_bytes())
    original=root/'ordered'
    original.mkdir()
    for out,inputs in ((original,source),(root,root)):
        cmd=[str(source/'simv'),'+UVM_TESTNAME=stories_test','+ntb_random_seed=8600',
             '+UVM_VERBOSITY=UVM_LOW','+ROOT='+str(inputs),'+CASE=smoke','+FENCE']
        with (out/'sim.log').open('w') as f:
            subprocess.run(cmd,cwd=out,stdout=f,stderr=subprocess.STDOUT,timeout=600,check=True)
        check_uvm((out/'sim.log').read_text(),dict(requests=(root/'smoke.txt').read_text().splitlines(),positions=30))
    def logical(path):
        for row in path.read_text().splitlines():
            fields=row.split()
            if fields[0] in ('B','I','R'):
                del fields[1]
            yield fields
    baseline=source/'01_stories_test_8600'/'events.txt'
    require(list(logical(baseline))==list(logical(original/'events.txt')),'fixed fence changed results')
    require(digest(source/'image.txt')!=digest(root/'image.txt'),'permutation was ineffective')
    require(digest(original/'events.txt')==digest(root/'events.txt'),'load order changed the trace')
    evidence=dict(seed=8821,words=len(image),image_sha256=digest(root/'image.txt'),
                  matched_trace_sha256=digest(root/'events.txt'))
    (root/'verified.json').write_text(json.dumps(evidence,indent=2)+'\n')
    print(evidence)


if __name__=='__main__':
    main()
