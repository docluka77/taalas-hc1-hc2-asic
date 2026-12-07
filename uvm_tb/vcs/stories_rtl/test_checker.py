"""Prove that single-bit corruptions and dropped events fail the normal scoreboard."""
import argparse
from pathlib import Path
import tempfile

from check import check_case, require
from prepare import hardware, assets, load, requests
from reference import checkpoint


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('build',type=Path)
    root=parser.parse_args().build.resolve()
    original=(root/'01_stories_test_8600/events.txt').read_text().splitlines()
    _,tok=load()
    cases,_=requests(tok)
    params=checkpoint(assets()/'stories260K.bin')
    def check(path):
        return check_case(path,'smoke',cases['smoke'],params,tok,hardware(root)['head_bits'])
    check(root/'01_stories_test_8600/events.txt')
    mutations=[('embedding','E',3),('feedback_id','D',2),('norm','T 0 1',4),
               ('output_projection','T 0 5',4),('down','T 0 12',4),
               ('query','S',4),('kv','S',5),('attention','F',3),
               ('logit','L',2),('winner','R',3),('drop_logit','L',None),
               ('drop_retirement','R',None)]
    with tempfile.TemporaryDirectory(dir=root) as tmp:
        path=Path(tmp)/'corrupt.txt'
        for name,prefix,col in mutations:
            lines=original.copy()
            indices=[i for i,line in enumerate(lines) if line.startswith(prefix+' ')]
            i=indices[3] if name=='feedback_id' else indices[0]
            if col is None:
                del lines[i]
            else:
                words=lines[i].split()
                if prefix in ('S','F'):
                    words[col]=format(int(words[col],16)^1,'064x')
                else:
                    words[col]=str(int(words[col])^1)
                lines[i]=' '.join(words)
            path.write_text('\n'.join(lines)+'\n')
            try:
                check(path)
            except ValueError as e:
                print('REJECT',name,str(e)[:120])
            else:
                raise AssertionError('undetected '+name)
    require(len(mutations)==12,'mutation count')


if __name__=='__main__':
    main()
