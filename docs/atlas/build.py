"""Rebuild the research atlas from versioned measurements, without EDA or model files."""
import csv
import hashlib
import json
from pathlib import Path
from xml.etree import ElementTree as ET
import matplotlib as mpl
mpl.use('Agg')
import matplotlib.pyplot as plt
from matplotlib.backends.backend_pdf import PdfPages
from matplotlib.patches import Rectangle, Polygon
import numpy as np

OUT = Path(__file__).resolve().parent
REPO = OUT.parents[1]
def read(name):
    return json.loads((REPO / 'results' / ('taalas_' + name + '.json')).read_text())
front = read('soc77_front_20261227')['simulation']
gpl = read('soc77_gpl_20261227')
split = read('soc77_split_cts_20261228')
steps = split['stages']
assert split['gpl_sha256'] == gpl['gpl']['output_sha256']['gpl.odb']
assert steps['legal1']['output_sha256']['legal1.odb'] == steps['cts']['output_sha256']['placed_cts.odb']
assert gpl['gpl']['physical_inputs'] == steps['cts']['physical_inputs']
for file, sha in steps['cts']['physical_inputs'].items():
    assert hashlib.sha256((REPO/'pnr/asap7'/file).read_bytes()).hexdigest() == sha
assert not steps['route1']['completed'] and not split['signoff']
rtl = read('20261218_stories260k_int8_int10')['precisions']
q = read('20261218_stories260k_quant_benchmark')['modes']
w = read('20261218_weight_arch_sg13g2')
kv = read('20261218_multidie4x8_depth1024')
drt = read('t6_drt_progress_20261229')
W,H = 1200,620
ink,gray,light,paper = '#162F49','#466176','#C7D6E1','#F3F7FA'
blue,teal,ochre,plum,red = '#165D9B','#006F65','#995109','#704893','#A33F31'
white = '#FFFFFF'
shades = {blue:'#E7F1FB',teal:'#E1F3ED',ochre:'#FFF0D8',plum:'#F2ECF9',gray:paper,ink:paper,red:'#FDECE8'}
mpl.rcParams.update({'pdf.fonttype':42,'svg.fonttype':'none','svg.hashsalt':'hc-atlas-v1',
    'font.family':'DejaVu Sans','font.size':17,'axes.labelcolor':ink,'text.color':ink,
    'xtick.color':gray,'ytick.color':gray,'axes.edgecolor':light,'axes.linewidth':1,
    'xtick.major.size':0,'ytick.major.size':0,'xtick.major.pad':8,'ytick.major.pad':8})
book=ET.Element('mxfile',host='app.diagrams.net')
pdf=PdfPages(OUT/'taalas-atlas.pdf',metadata={'Title':'Model-specific inference | Taalas HC1 / HC2 reconstruction','CreationDate':None,'ModDate':None})
def cell(value,style,**kw):
    tag=ET.SubElement(root,'mxCell',id=name+'-'+str(len(root)),parent='1',value=value,style=style,**kw)
    return tag
def geom(node,x,y,w,h):
    # Keep the editable labels attached to their blocks when moved in diagrams.net.
    for owner,x0,y0,w0,h0 in reversed(containers):
        if x0 <= x+w/2 <= x0+w0 and y0 <= y+h/2 <= y0+h0:
            node.set('parent',owner)
            break
    else:
        x0,y0=0,0
    if node.get('style').startswith('rounded='):
        containers.append((node.get('id'),x,y,w,h))
    ET.SubElement(node,'mxGeometry',x=str(round(x-x0,2)),y=str(round(y-y0,2)),width=str(round(w,2)),height=str(round(h,2)),**{'as':'geometry'})
def rect(x,y,w,h,fill=white,edge=light,lw=1.5):
    canvas.add_patch(Rectangle((x,y),w,h,edgecolor=edge,facecolor=fill,lw=lw))
    if edit:
        geom(cell('',f'rounded=0;fillColor={fill};strokeColor={edge};strokeWidth={lw};',vertex='1'),x,y,w,h)
def txt(x,y,s,sz=18,c=ink,b=False,a='left'):
    s=str(s)
    label=canvas.text(x,y,s,fontsize=sz,color=c,ha=a,va='center',weight='bold' if b else 'normal')
    if edit:
        width=min(max(30,label.get_window_extent(fig.canvas.get_renderer()).width+4),2*min(x,W-x) if a=='center' else W-x if a=='left' else x)
        start=x-{'left':0,'center':.5,'right':1}[a]*width
        style=f'text;html=0;whiteSpace=nowrap;strokeColor=none;fillColor=none;align={a};verticalAlign=middle;spacing=0;fontFamily=Helvetica;fontSize={sz};fontStyle={int(b)};fontColor={c};'
        geom(cell(s,style,vertex='1'),start,y-sz*.60,width,sz*1.2)
def path(pts,c=ink,arrow=True,lw=2.3,dash=False):
    p=np.asarray(pts,dtype=float)
    if arrow:
        d=p[-1]-p[-2]
        d=d/np.linalg.norm(d)
        tip=p[-1].copy()
        wing=np.array([-d[1],d[0]])*5.4
        canvas.add_patch(Polygon([tip,tip-d*11+wing,tip-d*11-wing],color=c,zorder=3))
        p[-1]-=d*7
    canvas.plot(p[:,0],p[:,1],color=c,lw=lw,ls='--' if dash else '-',solid_capstyle='butt')
    if edit:
        style='endArrow='+('block' if arrow else 'none')+f';strokeWidth={lw};strokeColor={c};dashed={int(dash)};rounded=0;'
        g=ET.SubElement(cell('',style,edge='1'),'mxGeometry',relative='1',**{'as':'geometry'})
        for name,(x,y) in zip(('sourcePoint','targetPoint'),[pts[0],pts[-1]]):
            ET.SubElement(g,'mxPoint',x=str(x),y=str(y),**{'as':name})
        if len(pts)>2:
            arr=ET.SubElement(g,'Array',**{'as':'points'})
            for x,y in pts[1:-1]:
                ET.SubElement(arr,'mxPoint',x=str(x),y=str(y))
def box(x,y,w,h,title,sub,c):
    rect(x,y,w,h,shades[c],c,1.7)
    txt(x+w/2,y+h/2-14,title,20,c,True,'center')
    txt(x+w/2,y+h/2+15,sub,17,ink,False,'center')
def panel(x,y,s):
    txt(x,y,s,21,ink,True)
def page(n,slug,topic,title,subtitle,editable=False):
    global fig,canvas,edit,root,name,containers
    containers=[]
    edit=editable
    name=slug
    if edit:
        pg=ET.SubElement(book,'diagram',name=slug,id=slug)
        model=ET.SubElement(pg,'mxGraphModel',page='1',pageWidth=str(W),pageHeight=str(H),grid='0',background=white)
        root=ET.SubElement(model,'root')
        ET.SubElement(root,'mxCell',id='0')
        ET.SubElement(root,'mxCell',id='1',parent='0')
    fig=plt.figure(figsize=(W/72,H/72),dpi=72,facecolor=white)
    canvas=fig.add_axes([0,0,1,1],xlim=(0,W),ylim=(H,0))
    canvas.axis('off')
    txt(32,29,f'{n:02d}    /    '+topic.upper(),16,blue,True)
    txt(1168,29,'TAALAS    /    HC1 + HC2     •     INDEPENDENT STUDY',15,gray,True,'right')
    txt(31,75,title,32,ink,True)
    txt(32,113,subtitle,19,gray)
    path([(32,140),(1168,140)],light,False,1.4)
def done(note):
    path([(32,563),(1168,563)],light,False,1.4)
    txt(32,592,note,17,gray)
    fig.canvas.draw()
    renderer=fig.canvas.get_renderer()
    for ax in fig.axes:
        for item in ax.texts+([] if ax is canvas else ax.get_xticklabels()+ax.get_yticklabels()):
            bb=item.get_window_extent(renderer)
            assert bb.xmin>=-1 and bb.xmax<=W+1 and bb.ymin>=-1 and bb.ymax<=H+1, (name,item.get_text())
    pdf.savefig(fig)
    fig.savefig(OUT/(name+'.svg'),metadata={'Date':None,'Title':name,'Description':note})
    svg=OUT/(name+'.svg')
    svg.write_text(svg.read_text().replace("'DejaVu Sans';","'DejaVu Sans', Arial, sans-serif;"))
    svg.write_text(''.join(line.rstrip()+'\n' for line in svg.read_text().splitlines()))
    plt.close(fig)
def axes(x,y,w,h,direction='y'):
    ax=fig.add_axes([x/W,1-(y+h)/H,w/W,h/H])
    ax.spines[['left','top','right']].set_visible(False)
    ax.grid(axis=direction,color='#DCE5EC',lw=1)
    ax.set_axisbelow(True)
    return ax

# Plate 1: the shared checkpoint is the only connection between these two builds.
assert w['hc1_3b6b_zeros']==264 and w['int8_zeros']==11
page(1,'architecture','Architecture','Where do the weights live?',
     'One pretrained checkpoint supplies two independent circuits. Only the upper path generates tokens.',True)
rect(32,214,191,260,paper,light)
txt(127,250,'Stories260K',23,ink,True,'center')
txt(127,280,'5 layers  ·  d = 64',17,gray,False,'center')
for i in range(5):
    x,y=62+i*6,309+i*10
    if i<4:
        path([(x+6,y+66),(x,y+66),(x,y),(x+106,y),(x+106,y+10)],blue,False,1.4)
    else:
        rect(x,y,106,66,white,blue,1.4)
        for j in range(4):
            for k in range(7):
                rect(95+k*13,358+j*12,9,8,blue if j==0 else '#B7D1EB',white,.1)
txt(127,445,'Model parameters',17,blue,True,'center')
path([(223,277),(277,277)],blue)
path([(223,423),(249,423),(249,460),(277,460)],teal)
panel(277,174,'a   /   Programmable decoder')
txt(1168,174,'SoC test  •  77 SRAM macros',18,blue,True,'right')
for x,width,title,sub in [(277,177,'DMA load','58,905 words'),(497,183,'SRAM','weights + KV'),(723,207,'Layer engine','4 × 16 MAC lanes'),(973,195,'LM head','512 logits')]:
    box(x,232,width,90,title,sub,blue)
for x in [454,680,930]:
    path([(x,277),(x+43,277)],blue)
path([(1071,322),(1071,351),(826,351),(826,322)],plum)
txt(950,371,'Greedy token feedback',16,plum,True,'center')
panel(277,404,'b   /   Hardwired query projection')
txt(1168,404,'Separate build  •  1,024 coefficients',18,teal,True,'right')
for x,width,title,sub in [(277,177,'Layer 0','16 × 64 of WQ'),(497,183,'3 b + 6 b','264 zeros'),(723,207,'Shared terms','shift + add'),(973,195,'16 outputs','1 cycle / slice')]:
    box(x,424,width,78,title,sub,teal)
for x in [454,680,930]:
    path([(x,463),(x+43,463)],teal)
txt(277,532,'The lower path specializes one matrix slice. Its energy cost cannot be read as energy per token.',18,gray)
done('Sources    SoC VCS regression  •  Stories260K decoder RTL  •  IHP SG13G2 weight-circuit comparison')

tokens=front['inference_tokens']
assert len(tokens)==8 and front['hil']['weight_package']['words']==58905
page(2,'transactions','Host interface','What crosses the clock boundary?',
    'Five asynchronous FIFOs separate model loading, control, input IDs and the two return streams.',True)
for x,caption,c in [(32,'HOST  /  AXI4-Lite + stream',blue),(480,'FIFO  /  bits × entries',gray),(826,'CORE  /  decoder',teal)]:
    txt(x,174,caption,20,c,True)
for i,(src,shape,dst) in enumerate([('DMA  ·  128-bit payload','163 × 16','Address + two SECDED fields'),
     ('Command register','30 × 8','Prompt and answer lengths'),('Prompt token','20 × 16','Input vocabulary check'),
     ('Retired token + flags','20 × 16','Token, position and status'),('Logit index + score','41 × 16','512 scores per position')]):
    y=198+52*i
    c=blue if i<3 else plum
    for x,ww,t in [(32,342,src),(474,252,shape),(826,342,dst)]:
        rect(x,y,ww,41,shades[c],c,1)
        txt(x+ww/2,y+21,t,18,c if x==474 else ink,x==474,'center')
    for x in (374,726):
        pair=[(x,y+21),(x+100,y+21)]
        path(pair if i<3 else pair[::-1],c)
txt(32,488,'Returned IDs',19,plum,True)
for i,tok in enumerate(tokens):
    x=211+i*93
    rect(x,464,77,48,shades[plum],plum)
    txt(x+38,488,tok,23,plum,True,'center')
txt(1168,489,'VCS  /  INT10',17,plum,True,'right')
txt(32,536,'TCK uses a separate event synchronizer for the memory test. It does not carry tokens.',18,gray)
done('Source    77-macro RTL test  •  35 CSR offsets  •  CRC-32 0x0f61720f  •  IDs are in retirement order, not to time scale.')

rows=list(csv.DictReader((REPO/'docs/benchmark_data/stories_pipeline_cycles.csv').open()))
assert len(rows)==511
p=np.array([int(r['position']) for r in rows])
assert np.array_equal(p,np.arange(1,512))
def cycles(s):
    a=np.array([int(r[s+'_int10_cycles']) for r in rows])
    assert all(int(r[s+'_int8_cycles'])==v for r,v in zip(rows,a))
    return a
old,new=cycles('old'),cycles('new')
assert (old==12135+20*p).all() and (new==12142+5*p).all()
page(3,'cycles','Decoder schedule','Four KV groups cut the cost of a longer context',
    'RTL retirement intervals for one dependent sequence. The two head precisions have identical cycle counts.')
panel(32,177,'a   /   Cycles per dependent answer')
ax=axes(104,223,555,243)
ax.set_xlim(0,511)
ax.set_ylim(11200,23100)
ax.set_xticks([1,128,256,384,511])
ax.set_yticks([12000,15000,18000,21000],['12k','15k','18k','21k'])
ax.fill_between(p,new,old,color=shades[teal])
for z,c in [(old,gray),(new,teal)]:
    ax.plot(p,z,color=c,lw=3.5)
    ax.scatter([511],[z[-1]],s=77,c=c,zorder=5,clip_on=False)
    ax.text(490,z[-1]-(1650 if z is new else 2800),f'{z[-1]:,}',ha='right',color=c,weight='bold')
ax.text(55,19300,'12,135 + 20p',color=gray,weight='bold')
ax.text(200,14100,'12,142 + 5p',color=teal,weight='bold')
txt(380,530,'Position p at the end of the interval',18,gray,False,'center')
panel(724,177,'b   /   Same-clock comparison')
for y,t,bef,aft in [(232,'Mean of 511 intervals',old.mean(),new.mean()),(340,'Last interval',old[-1],new[-1])]:
    txt(724,y,t,19,gray)
    txt(724,y+42,f'{bef:,.0f}  →  {aft:,.0f}',25,ink,True)
    txt(1168,y+42,f'{bef/aft:.3f}×',26,teal,True,'right')
    path([(724,y+77),(1168,y+77)],light,False,1)
txt(724,464,'Four groups read 256 bits each.',20,ink,True)
txt(724,503,'That is 1,024 KV bits per scan cycle',18,gray)
txt(724,530,'across five sequential layer visits.',18,gray)
done('Source    stories_pipeline_cycles.csv  •  BOS only, no backpressure  •  excludes programming and host time')

a=w['architectures']
assert [r['cycles_per_16x64'] for r in a]==[64,16,1,64]
assert all(r['pnr']['drc_clean'] for r in a)
page(4,'weights','Specialization','What does one cycle per projection cost?',
    'The routed slice and the full-model quantization study use different outlier budgets. Read each panel separately.')
panel(32,176,'a   /   Routed 16 × 64 slice')
panel(625,176,'b   /   Software model on 1,536 positions')
txt(32,213,'IHP SG13G2   ·   die area in mm²',18,gray)
txt(625,213,'Agreement with FP32 top-1   ·   percent',18,gray)
for x,labels,v,limits,labels2,colors in [
    (32,['ROM','LUT × 4','3/6 CSE','SRAM'],[z['pnr']['die_area_um2']/1e6 for z in a],3.5,
        [str(z['cycles_per_16x64'])+' cyc' for z in a],[gray,blue,teal,gray]),
    (625,['INT10 head','INT8','3/6 PTQ','MXFP4'],[q[k]['fp32_top1_pct'] for k in ('int10_head','int8','hc1_3b6b','hc2_mxfp4')],100,
        [q[k]['fp32_top1_match'].split('/')[0]+' hits' for k in ('int10_head','int8','hc1_3b6b','hc2_mxfp4')],[blue,blue,ochre,plum])]:
    for j,(label,value,extra,col) in enumerate(zip(labels,v,labels2,colors)):
        y=269+j*64
        txt(x,y,label,17,ink,True)
        rect(x+126,y-12,216,24,paper,paper,0)
        rect(x+126,y-12,216*value/limits,24,col,col,0)
        txt(x+423,y,f'{value:.4f}' if x==32 else f'{value:.2f}',18,col,True,'right')
        txt(x+542,y,extra,17,gray,False,'right')
path([(596,171),(596,531)],light,False,1.2)
txt(32,523,'CSE generator   ·   4 outliers per 64 weights',18,teal,True)
txt(625,523,'3/6 PTQ   ·   8 outliers per 64 weights',18,ochre,True)
done('Sources    weight_arch_sg13g2  •  stories260k_quant_benchmark  •  original comparison run, before hardening')

page(5,'placement','Physical implementation','Where do the 77 SRAM macros sit?',
     'ASAP7 predictive platform. The drawing uses physical macro coordinates and dimensions on a 1,080 µm square die.')
panel(32,177,'a   /   Locked macro placement')
dims={'fakeram_2048x128':(66.50,166.60),'fakeram_512x128':(66.50,42),
      'fakeram7_256x32':(8.36,42),'fakeram7_2048x39':(20.33,166.6)}
plan=(REPO/'pnr/asap7/soc_macros.tsv').read_text().strip().splitlines()
colors=[blue,teal,plum,ochre]
counts=[0]*4
scale=332/1080
rect(32,209,332,332,paper,ink,1.8)
for row in plan:
    inst,master,x,y,ori=row.split('\t')
    i=1 if 'kv_group' in inst else 3 if inst.startswith('gen_mbist') else 0 if '.rows[' in inst else 2
    counts[i]+=1
    w0,h0=dims[master]
    u,v=int(x)/1000,int(y)/1000
    assert 0<=u<=1080-w0 and 0<=v<=1080-h0
    rect(32+u*scale,541-(v+h0)*scale,w0*scale,h0*scale,colors[i],white,.5)
assert counts==[16,24,21,16]
txt(198,370,'Logic region',18,gray,False,'center')
for j,(lab,n) in enumerate(zip(['Weights','KV + ECC','Tables','MBIST'],counts)):
    y=264+j*56
    rect(390,y-9,18,18,colors[j],colors[j],0)
    txt(419,y,lab,17,ink)
    txt(555,y,n,19,colors[j],True,'right')
txt(390,495,'61 + 16 = 77',20,ink,True)
panel(608,177,'b   /   Global placement density')
samples=gpl['nesterov_samples']
assert len(samples)==48 and samples[-1]['iteration']==470 and gpl['final_placement_overflow']==.099123
ax=axes(674,228,470,229)
ax.set_xlim(0,472)
ax.set_ylim(0,1)
ax.set_yticks([0,.25,.50,.75,1])
ax.set_xticks([1,100,200,300,400,470])
xx=[s['iteration'] for s in samples]
yy=[s['overflow'] for s in samples]
ax.plot(xx,yy,lw=2.5,marker='o',markersize=4,c=blue)
ax.text(30,.81,'0.983',color=blue,weight='bold')
ax.text(464,.30,'0.103',ha='right',color=blue,weight='bold')
txt(909,511,'Nesterov iteration',17,gray,False,'center')
txt(892,540,'Solver exit    0.099123',18,blue,True,'center')
done('Source    soc_macros.tsv + 48 GPL samples  •  blank areas omit standard cells  •  density overflow is not routing overflow')

page(6,'repair','Timing repair','Why keep the first setup repair?',
     '77-macro SoC  /  SS logic, nominal memory and placement RC. Each column follows a fresh timing analysis.')
s=[steps[k]['metrics'] for k in ['baseline','score1','score2']]
assert split['selected']=='legal1' and s[2]['setup_tns_ps']<s[1]['setup_tns_ps']
rect(689,161,220,324,shades[teal],white,0)
for i,label in enumerate(['Baseline','Pass 1  /  kept','Pass 2']):
    txt(552+247*i,194,label,21,teal if i==1 else ink,True,'center')
for j,(label,key,k,fmt) in enumerate([
    ('Setup WNS    (ps)','setup_wns_ps',1,',.2f'),('Setup TNS    (ns)','setup_tns_ps',.001,',.2f'),
    ('Negative setup endpoints','max_negative_endpoints',1,',d'),('Hold WNS    (ps)','hold_wns_ps',1,',.2f'),
    ('Negative hold endpoints','min_negative_endpoints',1,',d')]):
    y=248+j*52
    path([(32,y-26),(1168,y-26)],light,False,1)
    txt(37,y,label,19,ink,j<2)
    for i,m in enumerate(s):
        txt(552+247*i,y,format(m[key]*k,fmt).replace('-','−'),21,teal if i==1 else red if i==2 and j==1 else ink,i==1,'center')
txt(32,524,'Pass 2 improves the worst setup path by 39.12 ps, but adds 29.77 ns of aggregate setup deficit.',20,ink,True)
done('Source    split CTS receipts  •  9,704 repair candidates at +20 ps  •  endpoint counts above use zero slack')

page(7,'timing','Timing evidence','Which paths still miss timing?',
     'Separate setups and separate parasitic models. Negative slack falls to the left of zero. All values are in ps.')
sta=read('20261220_asap7_7nm_signoff')['full_chip_stories260k_int10_53fakeram']['grt_3corner_ocv_sta_2500ps']['internal_reg2reg']
mb=read('20261223_mb600')['mbist']['sta']
panel(32,174,'a   /   53-SRAM decoder')
panel(627,174,'b   /   MBIST controller')
txt(32,209,'2,500 ps  ·  GRT estimates  ·  internal flops',17,gray)
txt(627,209,'600 ps  ·  detailed route  ·  extracted RC',17,gray)
def margins(x,y,caption,values,scale):
    txt(x,y,caption,17,ink,True)
    zero=x+294
    for i,(lab,v) in enumerate(zip(['SS','TT','FF'],values)):
        z=y+35+32*i
        c=teal if v>=0 else red
        txt(x,z,lab,17,gray,True)
        width=v*scale
        rect(min(zero,zero+width),z-7,max(.5,abs(width)),14,c,c,0)
        txt(x+531,z,f'{v:+,.2f}'.replace('-','−'),17,c,True,'right')
    path([(zero,y+19),(zero,y+114)],ink,False,1.2)
margins(32,250,'Setup slack',[v['setup_slack_ps'] for v in sta.values()],.128)
margins(32,402,'Hold slack',[v['hold_slack_ps'] for v in sta.values()],2.85)
margins(627,250,'Setup slack',[v['max']['clk_i']['slack_ps'] for v in mb.values()],.46)
margins(627,402,'Reset removal',[v['min']['asynchronous']['slack_ps'] for v in mb.values()],2.76)
path([(596,164),(596,542)],light,False,1)
done('Sources    ASAP7 53-macro GRT + MB600 receipts  •  compare signs and numbers across panels, not bar lengths')

t=kv['topology']
u=kv['dynamic_uvm_metrics']
assert t['users']==64 and t['kv_context_depth']==1024 and t['attention_sink_pos']==4
assert u['c2c_link_transfers']==[1105]*3
page(8,'ring','Partitioned KV store','After physical row 65,535, where does the next token go?',
     'Partition test  /  64 users × 1,024 slots per layer. Four protected slots survive a wrap.',True)
panel(32,176,'a   /   User 63  ·  row = 63 × 1,024 + slot')
for x,slot in zip([32,160,288,416,544,672,912,1040],[0,1,2,3,4,5,1022,1023]):
    color=blue if slot<4 else teal if slot in [4,5] else plum
    box(x,218,120,78,f'Slot {slot}',f'{63*1024+slot:,}',color)
txt(846,252,'···',29,gray,True,'center')
path([(1100,296),(1100,328),(604,328),(604,296)],ochre)
txt(850,356,'Wrap to slot 4  /  row 64,516',17,ochre,True,'center')
txt(32,338,'Slots 0–3 retain the attention sink.',18,blue,True)
panel(32,400,'b   /   Four partitions  ·  eight tiles each')
for j,x in enumerate([32,347,662,977]):
    box(x,439,190,80,f'Die {j}',f'Layers {j*8}–{j*8+7}',gray)
    if j<3:
        path([(x+190,479),(x+315,479)],teal)
        txt(x+252,457,'1,105',17,teal,True,'center')
        txt(x+252,501,'transfers',16,gray,False,'center')
done('Source    4 × 8 UVM test  •  35,360 layer executions  •  SEC correction on die 3 and DED isolation on die 2')

page(9,'routing','Detailed routing','How many routing markers remain?',
     'IHP SG13G2  /  two independent decoder runs. Points mark completed iterations or samples within one iteration.')
panel(32,177,'a   /   Completed iterations')
panel(629,177,'b   /   Latest partial iterations')
left=axes(112,222,420,247)
right=axes(711,222,423,247)
for key,lab,c,marker in [('t6_shift320','T6',blue,'o'),('earlier_balance_run','Balance',plum,'s')]:
    z=drt[key]
    v=list(z['completed_iteration_markers'].values())
    left.plot(range(len(v)),np.array(v)/1e6,marker=marker,color=c,lw=2.8,label=lab,markersize=7)
    xx=[r['percent'] for r in z['samples']]
    yy=[r['markers'] for r in z['samples']]
    right.plot(xx,np.array(yy)/1000,marker=marker,color=c,lw=2.8,markersize=7)
    right.text(84,yy[-1]/1000+55,f"{lab}  •  iter {z['active_iteration']}   /   {yy[-1]:,}",ha='right',color=c,weight='bold',fontsize=16)
left.set(ylim=(0,2.8),xticks=range(8))
left.set_yticks([0,.5,1,1.5,2,2.5],['0','0.5M','1M','1.5M','2M','2.5M'])
left.legend(loc='upper right',frameon=False)
right.set(xlim=(7,86),ylim=(270,553),xticks=range(10,81,10))
right.set_yticks([300,350,400,450,500,550],[f'{x}k' for x in range(300,551,50)])
txt(320,531,'Optimization iteration',18,gray,False,'center')
txt(924,531,'Progress within iteration (%)',18,gray,False,'center')
done('Source    29 December log snapshot  •  incomplete runs  •  the two designs have different layouts and iteration counts')
pdf.close()
ET.ElementTree(book).write(OUT/'architecture.drawio',encoding='utf-8',xml_declaration=True)
print('Atlas rebuilt. Three editable schematics and nine vector plates.')
