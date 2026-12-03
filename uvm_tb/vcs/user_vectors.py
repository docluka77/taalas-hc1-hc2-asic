"""Per-context references independent of hardware arbitration order."""
import sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[2]/'golden_model'))
from hc1_layer_reference import layer,rom,sample_token

def generate(path,n,feedback):
    with path.open('w') as f:
        for u in range(n):
            history=[[] for _ in range(32)]
            token=(53+73*u)%256
            for pos in range(16 if feedback else 1+(7*u+3)%11):
                if not feedback:
                    token=(53+73*u+31*pos)%256
                data=rom(0x5441e000,(token>>6)&3,token%64) % (1<<96)
                words=[]
                for l in range(32):
                    y=layer(data,l,history[l])[-1]
                    words.append('%064x'%y)
                    data=y%(1<<96)
                sampled=sample_token(y,u&7)
                print(u,pos,'%05x'%token,'%05x'%sampled,*words,file=f)
                token=sampled

if __name__=='__main__':
    out=Path(sys.argv[1])
    for mode in ['mixed','feedback']:
        generate(out/(mode+'.hex'),int(sys.argv[2]),mode=='feedback')
