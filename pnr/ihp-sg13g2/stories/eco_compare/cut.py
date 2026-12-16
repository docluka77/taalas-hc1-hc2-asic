"""Extract the real Flash driver, local load, three AOIs and all inserted buffers."""
from pathlib import Path
import argparse
import json
import re
import hashlib

BUF='sg13g2_buf_16'
AOI='sg13g2_a22oi_1'
DRIVER='wire58678'
NEAR='_1286566_'
TAPS={'_1326742_':'B1','_1326869_':'A2','_1327120_':'A2'}
BASE={DRIVER:BUF,NEAR:BUF,**{x:AOI for x in TAPS}}
EXTRA={'orig':[], 'split':['flash_leg_'+str(i) for i in range(1,10)], 'bend':['common_leg_1']}


def require(ok, why):
    if not ok:raise ValueError(why)


def read(path,mode):
    expected={**BASE,**{b:BUF for b in EXTRA[mode]}}
    rows={}
    h=hashlib.sha256()
    seen=set()
    nets={'net58678',*(b+'_out' for b in EXTRA[mode])}
    tokens=set(n.encode() for n in nets)
    relevant=re.compile(b'net58678|flash_leg_|common_leg_1|_1326742_|_1326869_|_1327120_|_1286566_|wire58678')
    with path.open('rb') as f:
        for row in f:
            h.update(row)
            if not relevant.search(row):
                continue
            parts=row.rstrip(b'\n').split(b'\t')
            if parts[0]!=b'I':
                require(not (tokens & set(parts)),'external terminal on internal branch')
                continue
            inst=parts[1].decode()
            if inst not in expected:
                require(not (tokens & set(parts[4::2])),'unexpected tap '+inst)
                continue
            fields=[v.decode() for v in parts[3:]]
            pins=dict(zip(fields[::2],fields[1::2]))
            master=expected[inst]
            require(inst not in rows and master==parts[2].decode() and len(fields)==2*len(pins),'bad row '+inst)
            require(pins.keys()==({'A','X'} if master==BUF else {'A1','A2','B1','B2','Y'}),'bad pins')
            require(all(re.fullmatch(r'[a-zA-Z_]\w*',n) for n in pins.values()),'unexpected or open net')
            rows[inst]=pins
    require(rows.keys()==expected.keys(),'missing branch cells')
    require(rows[DRIVER]['X']=='net58678' and rows[NEAR]['A']=='net58678','wrong local leg')
    for sink,tap in TAPS.items():
        net=rows[sink][tap]
        visited=set()
        while net!='net58678':
            require(net.endswith('_out') and net[:-4] in EXTRA[mode] and net not in visited,'bad branch')
            name=net[:-4]
            require(rows[name]['X']==net,'wrong buffer output')
            visited.add(net);seen.add(name);net=rows[name]['A']
        require(len(visited)=={'orig':0,'split':3,'bend':1}[mode],'depth')
    require(seen==set(EXTRA[mode]),'lost leg')
    outputs=[rows[NEAR]['X']]+[rows[n]['Y'] for n in TAPS]
    inputs={rows[DRIVER]['A']}
    for name,tap in TAPS.items():
        inputs.update(net for k,net in rows[name].items() if k not in [tap,'Y'])
    require(not set(outputs)&inputs and not nets&(set(outputs)|inputs) and len(set(outputs))==4,'aliased port')
    return rows,sorted(inputs),outputs,h.hexdigest()


def render(rows,inputs,outputs,mode,name,mutate=False):
    pads=inputs+outputs
    body=['module '+name+'('+','.join(pads)+');','input '+','.join(inputs)+';','output '+','.join(outputs)+';',
          'wire '+','.join(['net58678']+[n+'_out' for n in EXTRA[mode]])+';']
    for gate,pins in sorted(rows.items()):
        terms=dict(pins)
        if mutate and gate=='_1326742_':
            terms['B1']=terms['A1']
        body.append(BASE.get(gate,BUF)+' '+gate+'('+','.join('.'+k+'('+v+')' for k,v in terms.items())+');')
    return '\n'.join(body+['endmodule',''])


def export(lib,orig,split,bend):
    text=lib.read_text()
    model=''
    for master in [BUF,AOI]:
        matches=re.findall(r'(?ms)^module '+master+r' .*?^endmodule\b',text)
        require(len(matches)==1,'missing gate model')
        # Logic-only proof. The original timing blocks include ifnone arcs.
        logical,count=re.subn(r'(?ms)^\s*specify\s*$.*?^\s*endspecify\s*$','',matches[0])
        require(count==1,'unexpected specify block')
        model+=logical+'\n'
    data={}
    for mode,path in [('orig',orig),('split',split),('bend',bend)]:
        rows,ins,outs,sha=read(path,mode)
        if mode=='orig':ports=ins,outs
        require(ports==(ins,outs),'changed interface')
        data[mode]=dict(sha256=sha,instances=len(rows),outputs=outs,inputs=ins)
        if mode=='orig':
            ref=render(rows,ins,outs,mode,'ref_gate')
            Path('ref.v').write_text(model+render(rows,ins,outs,mode,'cone'))
            continue
        Path(mode+'.v').write_text(model+render(rows,ins,outs,mode,'cone'))
        for mutate in [False,True]:
            body=model+ref+render(rows,ins,outs,mode,'impl_gate',mutate)
            body+='module miter('+','.join(ins)+',bad);\ninput '+','.join(ins)+';\noutput bad;\n'
            body+='wire [3:0] a,b;\n'
            for typ,vec in [('ref_gate','a'),('impl_gate','b')]:
                body+=typ+' u'+vec+'('+','.join(ins+[vec+'['+str(i)+']' for i in range(4)])+');\n'
            body+='assign bad=|(a^b);\nendmodule\n'
            Path(mode+('_fault' if mutate else '_proof')+'.v').write_text(body)
    Path('inputs.json').write_text(json.dumps(data,indent=2)+'\n')


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    for k in ['lib','orig','split','bend']:p.add_argument(k,type=Path)
    export(**vars(p.parse_args()))

