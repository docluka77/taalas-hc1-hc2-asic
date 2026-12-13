"""Compare full four-row INT10 checkpoints with the same physical recipe."""
import hashlib
import json
import re
import sys
from pathlib import Path


def check(ok,msg):
    if not ok:
        raise ValueError(msg)


def digest(p):
    h=hashlib.sha256()
    with p.open('rb') as f:
        for b in iter(lambda:f.read(1048576),b''):
            h.update(b)
    return h.hexdigest()


def get(p):
    return json.loads(p.read_text())


def timing(s):
    def first(name):
        return re.search('^'+name+': (\\S+)',s,re.M)[1]
    return dict(start=first('Startpoint'),end=first('Endpoint'),
                slack_ns=float(re.search(r'([-0-9.]+)\s+slack \(',s)[1]))


def annotate(root,result):
    # Translate automatically numbered FF endpoints back to mapped Q nets.
    endpoints=set()
    def visit(d,labels=None):
        for k,v in list(d.items()):
            if isinstance(v,dict):
                visit(v,labels)
            elif k in ('start','end') and re.fullmatch(r'_\d+_',v):
                endpoints.add(v)
                if labels and v in labels:
                    d[k+'_q']=labels[v]
    visit(result)
    labels={}
    inst=None
    with (root/'map10/isolated.v').open() as f:
        for line in f:
            if line.startswith('  sg13g2_df'):
                inst=line.split()[1]
            elif line.startswith('  );'):
                inst=None
            elif inst in endpoints and '.Q(' in line:
                labels[inst]=line.split('.Q(')[1].split(')')[0].strip()
    visit(result,labels)


def measure(root,prev,stage):
    pd=root/'pd'
    inp=get(pd/(stage+'.inputs.json'))
    check(inp==get(pd/'spread_db.inputs.json'),'mixed stages')
    for name,h in inp['mapped'].items():
        check(digest(root/'map10'/name)==h,'wrong mapped input')
    log=(pd/(stage+'.log')).read_text()
    check('STORIES_STAGE_OK 10 '+stage in log,'incomplete '+stage)
    clocks=get(pd/(stage+'.limits.json'))
    check(clocks['observations']==1416 and clocks['macros']==118,'incomplete clock audit')
    data=dict(mapped=inp['mapped'],clock_slews=clocks,
              flops=int(re.search(r'REGISTER_CLOCK_PINS (\d+)',log)[1]),
              area_um2=int(re.search(r'Design area (\d+) u',log)[1]),
              cts_sha256=digest(pd/(stage+'.odb')),
              repair_sha256=digest(pd/'repair.odb'),
              hpwl_um=float(re.search('legalized HPWL +([0-9.]+)',(pd/'spread_db.log').read_text())[1]))
    for c in ['ss','tt','ff']:
        for delay in ['max','min']:
            s=(pd/f'{stage}.{c}.{delay}.rpt').read_text()
            check('clock network delay (propagated)' in s and 'Corner: '+c in s,'bad corner')
            data[c+'_'+delay]=timing(s)
    if prev:
        s=(root/'repaired/new.placed.log').read_text()
        check('PLACED_OK' in s and get(root/'repaired/metrics.json')['new']['odb_sha256']==data['repair_sha256'],'baseline')
        setup=s.split('BEGIN_top')[1].split('BEGIN_hold')[0]
        check('/A_ADDR[6]' in setup and timing(setup)['slack_ns']==-22.11065,'wrong baseline')
        data['FULL_SETUP']=timing(setup)
        data['FULL_HOLD']=timing(s.split('BEGIN_hold')[1])
    else:
        s=(root/'cfg2.log').read_text()
        check('CFG_STA_FINISHED' in s,'no probe')
        data['bus']=dict(zip(['ports','pins','macros'],map(int,re.search(
            'BUS_COUNTS ports=(\\d+) pins=(\\d+) macros=(\\d+)',s).groups())))
        parts=re.split(r'^(DIRECT_CHECK|BUS_DIRECT|BUS_TO_SRAM|BUS_FROM_HOST|TO_SRAM|FROM_HOST|FULL_SETUP|FULL_HOLD)$',s,flags=re.M)
        check(len(parts)==17,'missing checks')
        for key,part in zip(parts[1::2],parts[2::2]):
            if key in ['DIRECT_CHECK','BUS_DIRECT']:
                check('No paths found' in part and 'Startpoint:' not in part,'uncut path')
                data[key]='No paths found'
            else:
                data[key]=timing(part)
        check('/A_ADDR[6]' in s.split('\nTO_SRAM\n')[1].split('\nFROM_HOST\n')[0],'wrong SRAM pin')
    data['setup_tns_ns']=float(re.search('^tns ([-.0-9]+)',s,re.M)[1])
    annotate(root,data)
    return data


if __name__=='__main__':
    old,new=map(Path,sys.argv[1:3])
    stage=sys.argv[3] if len(sys.argv)>3 else 'spatial'
    i,j=(get(r/'map10/inputs.json') for r in (old,new))
    key='taalas_stories260k_top.sv'
    check(i['inputs'].pop(key)!=j['inputs'].pop(key) and i==j,'mapping mismatch')
    check(i['rows']==4 and i['bits']==10 and i['period_ns']==20,'different design point')
    print(json.dumps(dict(stage=stage,base=measure(old,True,stage),
                          candidate=measure(new,False,stage)),indent=2))
