"""Rebuild the fixed-weight figures from versioned measurements, without EDA or model files."""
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
data = read('fixed_projection_20261229')
sample = data['example']
proj = data['projections']
blocks = {b['key']:b for b in data['blocks']}
grid = read('fixed_ihp_grid_20261229')
ihp = read('20261219_commercial_readiness')['hardened_ihp_sg13g2_physical_signoff']['arch5b_hc1_3b6b_cse']
asap = read('20261220_asap7_7nm_signoff')['hardened_post_drt_0drc_blocks']['arch5b_hc1_3b6b_cse']
gen = REPO / 'experiments/weight_arch_compare/gen_architectures.py'
assert hashlib.sha256(gen.read_bytes()).hexdigest()==data['generator_sha256']
assert sample['groups']==[-12,-422,-1043,289] and sample['sum']==sum(sample['groups'])==-1188
assert data['results']['mismatches']==0 and sample['group_terms']==[9,16,12,9]
assert sample['column']==34 and sample['row']==12 and sample['activation']==33
assert sample['int8']['coefficient']==-118 and sample['mixed']['coefficient']==-13
assert sample['base_dot']==-575 and sample['outlier_dot']==-613 and sample['aligned_quarter_units']==-2913
assert blocks['csd']['csd_terms']==2528 and blocks['cse']['cse_terms']==1710
assert [blocks['q0'][k] for k in ['zero','single','double','cse_terms']]==[264,731,29,789]
assert sum(p['slots'] for p in proj.values())==12288
W,H = 1200,620
ink,gray,light,paper = '#162F49','#466176','#C7D6E1','#F3F7FA'
blue,teal,ochre,plum,red = '#165D9B','#006F65','#995109','#704893','#A33F31'
white = '#FFFFFF'
shades = {blue:'#E7F1FB',teal:'#E1F3ED',ochre:'#FFF0D8',plum:'#F2ECF9',gray:paper,ink:paper,red:'#FDECE8'}
mpl.rcParams.update({'pdf.fonttype':42,'svg.fonttype':'none','svg.hashsalt':'hc-projections-v1',
    'font.family':'DejaVu Sans','font.size':17,'axes.labelcolor':ink,'text.color':ink,
    'xtick.color':gray,'ytick.color':gray,'axes.edgecolor':light,'axes.linewidth':1,
    'xtick.major.size':0,'ytick.major.size':0,'xtick.major.pad':8,'ytick.major.pad':8})
book=ET.Element('mxfile',host='app.diagrams.net')
pdf=PdfPages(OUT/'fixed-projections.pdf',metadata={'Title':'Hardwired projections | Stories260K','CreationDate':None,'ModDate':None})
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
    txt(1168,29,'STORIES260K    /    FIXED WEIGHTS     •     LAYER 0',15,gray,True,'right')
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


def mid(x,y,s,sz=18,c=ink,b=False):
    txt(x,y,s,sz,c,b,'center')
def tag(x,y,w,h,s,c,sz=18):
    rect(x,y,w,h,shades[c],c)
    mid(x+w/2,y+h/2,s,sz,c,True)
def link(x,x2,y,c=ink,d=False):
    path([(x,y),(x2,y)],c,True,2.1,d)
def branch(x,y,ys,ends,c):
    path([(x,min([y]+ys)),(x,max([y]+ys))],c,False,2)
    for h,t in zip(ys,ends):
        link(x,t,h,c)
def sep(x,y,x2,y2):
    path([(x,y),(x2,y2)],light,False,1.25)
def chain(xs,ws,labels,y,c,d=False):
    for j,((title,sub),x,w) in enumerate(zip(labels,xs,ws)):
        box(x,y,w,74,title,sub,c[j])
        if j:
            link(xs[j-1]+ws[j-1],x,y+37,ochre if d else ink,d)

# 1. Draw the executable decoder, the measured fixtures and the proposed integration separately.
page(1,'projections','Transformer attention','Where can fixed weights replace a matrix read?',
     'Layer 0 has eight query heads, four key/value heads and 8 channels per head. Each tile has 16 output rows.',True)
panel(32,168,'a    Executable decoder   /   SRAM weights')
chain([32,238,455,692,909],[167,178,198,178,259],
      [('RMSNorm','64 channels'),('Q  /  K  /  V','64  /  32  /  32'),('RoPE + KV','rotate Q, K'),('Attention','4 GQA groups'),('O + residual','64 channels → FFN')],194,[blue]*5)
sep(32,291,1168,291)
panel(32,321,'b    Fixed-weight RTL   /   independent row slices')
txt(1168,321,'One tile = 16 × 64',18,teal,True,'right')
for i,(label,count) in enumerate(zip('QKVO',[4,2,2,4])):
    x=[32,390,620,850][i]
    txt(x,363,label,23,ink,True)
    for j in range(count):
        col=plum if i==0 and j==0 else teal
        tag(x+38+j*70,344,60,40,f'{label}{j}',col,18)
    txt(x,410,['RMSNorm trace','Same input','Same input','Pre-O attention trace'][i],17,gray)
txt(32,449,'Q0',18,plum,True)
txt(76,449,'RTL + routed netlists',18,ink)
txt(387,449,'11 other slices',18,teal,True)
txt(553,449,'Isolated RTL tests',18,ink)
txt(1168,449,'Separate input streams',17,gray,False,'right')
sep(32,473,1168,473)
txt(32,515,'PROPOSED',17,ochre,True)
for x,w,s in [(176,196,'Fixed Q / K / V'),(432,178,'Align scales'),(670,265,'RoPE · cache · attention'),(995,173,'Fixed O')]:
    tag(x,493,w,44,s,ochre)
    if x>176:
        link(x-60,x,515,ochre,True)
done('Blue   decoder RTL      •      Teal   isolated circuits      •      Purple   routed Q0      •      Dashed links   future integration')

# 2. Quantizer with exact order statistic and signed encodings.
page(2,'quantizer','Row quantization','Four coefficients get a finer scale in each row',
     'arch5b assigns one signed code to each weight. Selection happens once, before the RTL is generated.',True)
panel(32,175,'a    Rank by |weight|')
txt(32,219,'Row 12 of Q   /   64 coefficients',19)
for i in range(8):
    for j in range(8):
        q=i*8+j
        x,y=34+36*j,249+31*i
        c=plum if q<4 else blue
        rect(x,y,30,25,shades[c],c,1)
        if q<5:
            mid(x+15,y+12.5,str(q+1),15,c,True)
txt(32,523,'Ranks 1–4     /     Ranks 5–64',18,gray)
sep(355,160,355,540)
panel(382,175,'b    Steps from rank 5')
txt(382,217,'|w| at rank 5 = 0.33124956',19)
box(382,256,299,79,'60 base slots','s = |w| / 3 = 0.11041652',blue)
box(382,396,299,79,'4 outlier slots','s / 4 = 0.02760413',plum)
path([(531,335),(531,396)],plum)
txt(552,365,'÷ 4',18,plum,True)
txt(382,523,'Round to nearest, then clip.',18,gray)
sep(711,160,711,540)
panel(740,175,'c    Encode Q[12, 34]')
txt(740,217,f"FP32     {sample['fp32']:.8f}".replace('-','−'),21,ink,True)
txt(740,265,'Base code      [−4, +3]',19,blue,True)
txt(740,302,'0  (outlier slot)',20)
txt(740,364,'Outlier code      [−32, +31]',19,plum,True)
txt(740,401,'round(−0.36012733 / (s / 4)) = −13',18)
for j,z in enumerate('110011'):
    tag(740+j*47,436,41,42,z,plum,20)
txt(1041,457,'= −13',20,plum,True)
txt(740,523,'6-bit two’s complement',18,gray)
done('The grid is in magnitude order. The column address stays 34 in the emitted circuit. This experiment uses 4 outliers per row.')

# 3. Different encodings are alternative builds.
page(3,'digits','Constant multiplication','Three circuits for the same FP32 coefficient',
     'At Q[12, 34], the input is +33 (00100001). The INT8 and mixed encoders assign different integer coefficients.',True)
for x,s in [(32,'Implementation'),(328,'Signed terms'),(763,'Products at x = 33'),(1168,'Sum')]:
    txt(x,177,s,19,ink,True,'right' if x==1168 else 'left')
for i,(title,code,expr,sub,products,tot,c) in enumerate([
    ('arch4  ·  INT8 CSD','−118   /   10001010','+2¹  +  2³  −  2⁷','non-adjacent signed digits','66 + 264 − 4,224','−3,894',blue),
    ('arch5  ·  INT8 CSE','−118   /   10001010','−2⁷  +  5 × 2¹','5x = (x << 2) + x','−4,224 + 330','−3,894',teal),
    ('arch5b  ·  3b + 6b','−13   /   110011','−1  −  3 × 2²','3x = (x << 1) + x','−33 − 396','−429',plum)]):
    y=204+97*i
    box(32,y,250,78,title,code,c)
    link(282,319,y+39,c)
    txt(330,y+23,expr,23,c,True)
    txt(330,y+56,sub,17,gray)
    link(687,735,y+39,c)
    txt(763,y+39,products,21)
    txt(1168,y+39,tot,24,c,True,'right')
sep(32,495,1168,495)
txt(32,528,'Terms per Q0 slice',18,ink,True)
for x,z,c in [(296,'2,528   INT8 CSD',blue),(570,'1,710   INT8 CSE',teal),(862,'789   mixed CSE',plum)]:
    txt(x,528,z,19,c,True)
done('Counts refer to signed contributions before synthesis. The two INT8 builds share one numerical oracle. Only arch5b changes precision.')
# 4. The single physical multiple is a logical net at the RTL boundary.
page(4,'reuse','Common subexpression elimination','One 3x term feeds six different output rows',
     'Q0, column 34. The other columns are omitted. Each branch shows the contribution to that row before reduction.',True)
panel(32,177,'a    Column-local logic')
panel(618,177,'b    Consumers of m3[34]')
box(32,234,157,82,'x_q[34]','8-bit  +33',blue)
link(189,248,275)
box(248,234,208,82,'m1 = +33','sign extend to 20',blue)
path([(352,316),(352,379)],blue)
box(210,379,284,86,'m3 = (m1 << 1) + m1','66 + 33 = 99',teal)
path([(494,422),(556,422)],teal,False)
rows={a['row']:a for a in sample['other_rows']}
rows[12]=sample['mixed']
assert sorted(rows)==[1,5,6,7,12,14]
centers=[233+i*53 for i in range(6)]
branch(556,422,centers,[618]*6,teal)
for (r,a),cy in zip(sorted(rows.items()),centers):
    c=plum if r==12 else teal
    tag(618,cy-20,94,40,'r = '+str(r),c)
    expr={-13:'−m1 − (m3 << 2)',-3:'−m3',-12:'−(m3 << 2)',3:'+m3'}[a['coefficient']]
    txt(745,cy,expr,20,c,True)
    txt(1168,cy,format(a['product'],'+d').replace('-','−'),21,c,True,'right')
txt(32,514,'m1 also enters rows 1 and 12 directly.',18,blue,True)
done('Across Q0, the emitted terms use 1x, 3x, 5x and 7x on 64, 45, 0 and 13 lanes. Synthesis may duplicate shared logic.')

# 5. Logical rather than technology-specific adder topology.
page(5,'reduction','Pipelined reduction','Follow row 12 through the adder network',
     'Q0 accepts 64 signed bytes on edge E. Each of the 16 rows reduces four groups, then registers one signed 24-bit dot.',True)
for x,lab in [(32,'E   /   x_q'),(252,'Combinational'),(525,'E + 1   /   sub_s2_q'),(927,'E + 2   /   out_q')]:
    txt(x,173,lab,19,ink,True)
ys=[231,304,377,450]
for j,(yy,g,h,n) in enumerate(zip(ys,sample['groups'],sample['group_hex'],[9,16,12,9])):
    c=plum if j==2 else blue
    tag(32,yy-25,165,50,f'cols {j*16}–{j*16+15}',c)
    link(197,252,yy,c)
    tag(252,yy-25,214,50,f'Σ   {n} signed terms',c)
    link(466,525,yy,c)
    tag(525,yy-25,222,50,f'{g:+,}   /   {h.upper()}'.replace('-','−'),c)
    path([(747,yy),(780,yy),(780,yy+(-20 if j in [1,3] else 20)),(801,yy+(-20 if j in [1,3] else 20))],c,False)
# The four inputs feed one expression. The drawing does not impose pairwise sums.
rect(801,230,72,221,shades[teal],teal)
mid(837,308,'Σ',32,teal,True)
mid(837,351,'s24',18,teal,True)
mid(837,380,'↑',19,teal)
link(873,927,340,teal)
box(927,292,241,96,'−1,188','0xFFFB5C',teal)
txt(32,519,'valid_i  →  v_s1_q',19,blue,True)
txt(525,519,'v_s2_q',19,blue,True)
txt(927,519,'valid_o',19,blue,True)
link(255,505,519,blue)
link(640,907,519,blue)
done('Groups are signed 20-bit values. All four sign-extend to 24 bits. The synthesis tool chooses the cell-level adder topology.')

# 6. Show the verified sum and the scaling boundary on the same terms.
page(6,'scales','Arithmetic boundary','Why a raw dot product still needs scale alignment',
     'The generator merges the base and outlier codes. Row 12 at BOS illustrates what a scale-aware implementation needs.',True)
panel(32,173,'a    Current arch5b output')
panel(618,173,'b    Proposed common unit   /   s ÷ 4')
sep(597,159,597,539)
for x,c,title,sub in [(32,teal,'Raw dot','−1,188'),(618,ochre,'Aligned','−2,913')]:
    box(x,218,181,80,'Base  ·  s','B = −575',blue)
    box(x,365,181,80,'Outlier  ·  s/4','T = −613',plum)
    future=c==ochre
    if future:
        link(x+181,x+222,258,c,True)
        tag(x+222,236,81,44,'× 4',c)
    for y,offset,src in [(258,-17,303 if future else 181),(405,17,181)]:
        path([(x+src,y),(x+340,y),(x+340,331+offset),(x+375,331+offset)],c,True,2.2,future)
    box(x+375,283,169,96,title,sub,c)
    mid(x+272,493,'4B + T = −2,913' if future else 'B + T = −1,188',23,c,True)
    mid(x+272,527,'Apply the row and activation scales next.' if future else 'B and T are reconstructed by the oracle.',17,gray)
done('Dashed path   proposed only. Each integer uses a different convention. A model evaluation must also apply activation scaling.')
# 7. Check a concrete projection and all independently tested row blocks.
page(7,'coverage','RTL replay','Twelve fixed slices cover all four matrices',
     'Each tile receives 332 vectors. The oracle multiplies signed integers directly, without using the CSE expansion.')
panel(32,175,'a    Composition of each 16 × 64 tile')
panel(763,175,'b    First BOS dot per matrix')
ax=axes(103,210,583,240)
labels=[key for key in blocks if blocks[key]['encoding']=='3b6b']
assert len(labels)==12
left=np.zeros(len(labels))
for k,label,c in [('zero','Zero',light),('single','1 term',teal),('double','2 terms',plum)]:
    values=np.array([blocks[name][k] for name in labels])
    ax.bar(range(12),values,width=.78,bottom=left,color=c,label=label)
    left+=values
assert (left==1024).all()
ax.set(ylim=(0,1024),yticks=[0,256,512,768,1024],xlim=(-.7,11.7))
ax.set_xticks(range(12),[m.upper() for m in labels],fontsize=15)
ax.legend(loc='upper center',bbox_to_anchor=(.5,-.14),ncol=3,frameon=False,fontsize=16)
for j,ss in enumerate(['Row 0','Decimal','Hex  /  24b']):
    txt([763,978,1168][j],221,ss,17,gray,True,'right' if j else 'left')
for i,key in enumerate('qkvo'):
    v=data['bos_row0'][key]
    yy=266+i*43
    txt(763,yy,key.upper()+'0',20,teal,True)
    txt(978,yy,f"{v['signed']:,}".replace('-','−'),20,ink,True,'right')
    txt(1168,yy,v['hex'].upper(),20,ink,False,'right')
sep(763,425,1168,425)
txt(763,459,'63,744 dots   /   0 mismatches',19,teal,True)
txt(763,495,'Plus 10,624 INT8 control dots',18,gray)
txt(763,525,'across arch4 and arch5.',18,gray)
done('Eight model traces + four directed patterns + 64 one-hot probes + 256 random vectors per block. O receives a separate trace.')

# 8. Actual gate cones from the exact routed netlist.
net=data['row12_cones']
bt=net['out_individual']['11']
assert bt['cells']==146 and bt['levels']==18 and bt['group_bits']==[12]*4
assert net['sub_s2_all']['cells']==3598 and net['out_all']['cells']==332
page(8,'cones','IHP SG13G2   /   routed logic','Which gates feed output bit 11?',
     'Structural fan-in of Q0 row 12 from the routed 130 nm netlist. Stop at the first register outputs.')
panel(32,176,'a    Four cones before the partial registers')
panel(635,176,'b    After the partial registers')
for i,(z,cy) in enumerate(zip(net['sub_s2_groups'],[232,298,364,430])):
    c=plum if i==2 else blue
    tag(32,cy-22,103,44,f'G{i}',c)
    link(135,172,cy,c)
    rect(172,cy-19,z['cells']*.215,38,shades[c],c)
    txt(185,cy,f"{z['cells']:,} cells",17,c,True)
    txt(560,cy,str(z['levels'])+' levels',17,gray,False,'right')
sep(596,161,596,539)
ax=axes(681,218,470,198)
lv=bt['cells_by_level']
ax.bar(range(1,len(lv)+1),lv,color=[teal]*17+[plum],width=.8)
ax.set(xticks=[1,3,6,9,12,15,18],xlim=(.2,18.8),ylim=(0,max(lv)+2))
txt(937,467,'Logic level from source Q pins',17,gray,False,'center')
txt(32,489,'3,598 unique cells across all four cones',19,ink,True)
txt(32,526,'Shared cells appear in multiple bars.',17,gray)
txt(635,500,'146 cells   ·   48 partial bits + hold + valid',19,ink,True)
txt(635,530,'Each bar counts cells at one logic level.',17,gray)
done('18 December routed.v   •   Counts include buffers and enable logic. Structural depth alone gives no delay or timing slack.')

# 9. Preserve orientation and exact cell / path overlap in the floorplan grid.
assert grid['instances']==51270 and grid['ordinary_nets']==51490 and grid['vias']==333789
scale=grid['grid_pitch_um']
physical=[np.array(grid['bbox_area_dbu2'])/1e6/scale**2*100,np.array(grid['wire_dbu'])/1e3/scale**2]
assert abs(physical[1].sum()*scale**2-grid['centerline_total_um'])<1e-6
assert abs(physical[0].sum()*scale**2/100-grid['area_um2'])<1e-6
page(9,'layout','IHP SG13G2   /   spatial evidence','Where does the fixed projection use metal?',
     'Q0 before hardening. Both maps share a 44 × 44 grid in die coordinates. Each square spans 35 µm × 35 µm.')
for i,(a,x,title,unit) in enumerate(zip(physical,[32,618],['a    Instance footprint','b    Routed centerlines'],['% area','µm / µm²'])):
    panel(x,174,title)
    p=fig.add_axes([(x+85)/W,110/H,307/W,307/H])
    cmap=mpl.colors.LinearSegmentedColormap.from_list('atlas',['#F5F9FA','#BFDFDC','#61B2AE','#227887','#223E66','#261A40'])
    vmax=np.ceil(a.max()/(10 if not i else .5))*(10 if not i else .5)
    m=p.pcolormesh(np.arange(45)*scale,np.arange(45)*scale,a,cmap=cmap,vmin=0,vmax=vmax,shading='flat',rasterized=False)
    for f in [p.set_xticks,p.set_yticks]:
        f([0,770,1540],['0','770','1,540'],fontsize=16)
    cb=fig.colorbar(m,cax=fig.add_axes([(x+425)/W,110/H,17/W,270/H]))
    cb.solids.set_rasterized(False)
    cb.ax.tick_params(labelsize=16)
    mid(x+461,215,unit,17,gray,True)
    mid(x+239,544,'x (µm)',16,gray)
    txt(x+4,302,'y',16,gray,True)
    txt(x+4,325,'µm',15,gray)
done('51,270 instances   •   51,490 ordinary nets   •   3,298,396.605 µm of wire   •   333,789 vias   •   power routes excluded')

# 10. Timing and power belong to different operating points.
power=asap['full_netlist_real_sdf_vcd_power_ir']
p130=ihp['power_ir_em_tt_1p20v']
assert ihp['drc_violations']==asap['detailed_route_drc']==0
assert p130['full_netlist_vcd_annotated_pins']==49228 and power['internal_driver_pins_annotated']==41717
assert abs(1e6*power['total_mw']/714.286/1024-power['energy_fj_per_mac']) < .02
page(10,'ppa','Hardened Q0   /   two PDKs','Energy and timing belong to different tests',
     'Same 1,024 slots. TT power uses SDF gate activity. Both designs have zero detailed-route DRC markers.')
panel(32,176,'a    Full-netlist VCD power')
panel(670,176,'b    Register setup slack at target')
for x,t,c in [(316,'IHP 130 nm',blue),(532,'ASAP7',plum)]:
    mid(x,221,t,19,c,True)
for i,(label,a,b) in enumerate([
    ('Die (mm²)',f"{ihp['die_area_mm2']:.4f}",f"{asap['die_area_mm2']:.6f}"),
    ('TT clock (MHz)','50','714.286'),
    ('Pins annotated','49,228','41,717'),
    ('Power (mW)',str(p130['full_netlist_vcd_power_mw']),str(power['total_mw'])),
    ('fJ / MAC','1,324',str(power['energy_fj_per_mac']))]):
    cy=269+i*52
    if i==4:
        rect(32,cy-23,577,46,paper,paper)
    txt(42,cy,label,18,ink,i==4)
    for x,t,c in [(316,a,blue),(532,b,plum)]:
        mid(x,cy,t,20,c,i==4)
sep(633,157,633,541)
txt(685,225,'IHP   ·   20 ns',18,blue,True)
txt(1168,225,'ASAP7   ·   1 ns',18,plum,True,'right')
for j,(corner,z) in enumerate(zip(['ss','tt','ff'],asap['post_route_spef_sta'].values())):
    cy=282+j*66
    ss=ihp['hardened_sta_20ns'][corner+'_reg2reg_setup_hold_ns'][0]
    v=z['setup_slack_ps']/1000
    tag(683,cy-22,181,44,f'{ss:+.4f} ns',blue)
    mid(919,cy,corner.upper(),18,ink,True)
    tag(979,cy-22,188,44,f'{v:+.4f} ns'.replace('-','−'),red if v<0 else teal)
txt(670,478,'SS recovery is negative on both designs.',18,red,True)
txt(670,516,'IHP still reports 544 antenna nets.',18,gray)
done('IHP uses a foundry PDK. ASAP7 is predictive. Energy assumes full utilization. Power estimates use simulation activity.')
# 11. Map independent 16-row tiles to decoder head indices without inventing connections.
page(11,'gqa','Projection interfaces','How do 16-row slices map onto eight heads?',
     'The decoder pairs two query heads with each KV head. Dashed paths show the proposed connection of fixed slices.',True)
for x,s in [(32,'Query rows'),(267,'Key and value rows'),(631,'Rescale + attend'),(975,'Output rows')]:
    txt(x,175,s,19,ink,True)
for i in range(4):
    cy=239+75*i
    c=plum if i==0 else teal
    tag(32,cy-26,194,52,f'Q{i}   ·   h{2*i}, h{2*i+1}',c)
    first=8*i
    tag(267,cy-26,297,52,f'K{i//2} + V{i//2}    ·    rows {first}–{first+7}',teal)
    tag(631,cy-26,209,52,f'GQA {i}    ·    2 × 8',blue)
    tag(975,cy-26,193,52,f'O{i}   ·   {i*16}–{i*16+15}',teal)
    link(564,631,cy,ochre,True)
    path([(226,cy),(246,cy),(246,cy-36),(608,cy-36),(608,cy-13),(631,cy-13)],ochre,True,1.7,True)
    path([(840,cy),(870,cy)],ochre,False,2,True)
    link(923,975,cy,ochre,True)
rect(870,210,53,278,shades[ochre],ochre)
for j,s in enumerate(['C','O','N','C','A','T']):
    mid(896,267+j*32,s,18,ochre,True)
txt(32,524,'RoPE acts on Q and K. Each KV pair is cached.',18,gray)
txt(1168,524,'Each O slice needs all 64 attention channels.',18,ochre,True,'right')
done('Independent RTL tests bypass these links. The SRAM decoder already implements GQA. The fixed-weight layer still needs integration.')

# 12. Extracted final gate types and register feedback, not a guessed ripple tree.
assert net['tail']['gate']=='a21oi' and net['tail']['data']=='xnor2' and net['tail']['hold']=='nor2'
page(12,'output','IHP SG13G2   /   output gate cone','How does the last gate hold an output bit?',
     'Q0 row 12, bit 11 maps to out_vec_o[299]. The end of the routed cone selects a new sum or holds the previous bit.',True)
panel(32,173,'a    Actual cell functions at the end of the 146-cell cone')
tag(32,222,173,48,'AOI21',blue)
tag(32,296,173,48,'NAND2',blue)
path([(205,246),(248,246),(248,265),(295,265)],blue)
path([(205,320),(248,320),(248,302),(295,302)],blue)
box(295,239,177,88,'XNOR2','n = ¬sum',blue)
box(295,387,177,77,'NOR2','h = ¬(v + q)',plum)
tag(32,376,173,46,'v_s2_q',teal)
link(205,295,399,teal)
path([(227,399),(227,363),(562,363),(562,276),(634,276)],teal)
path([(472,283),(521,283),(521,238),(634,238)],blue)
path([(472,426),(608,426),(608,319),(634,319)],plum)
box(634,215,220,129,'AOI21','¬((v · n) + h)',ink)
link(854,943,279,ink)
box(943,228,225,102,'D flip-flop','out_q[299]',teal)
path([(1055,330),(1055,479),(254,479),(254,447),(295,447)],plum)
txt(843,454,'registered q',17,plum,True)
txt(32,526,'v = 0    →    D = q',20,plum,True)
txt(420,526,'v = 1    →    D = sum',20,blue,True)
txt(1168,526,'Buffers collapsed for clarity',17,gray,False,'right')
done('Active-low reset and clock pins omitted. The Boolean labels use + for OR, · for AND and ¬ for inversion.')
pdf.close()
ET.ElementTree(book).write(OUT/'architecture.drawio',encoding='utf-8',xml_declaration=True)
print('Fixed projection figures rebuilt.')
