// Regenerate from the repository root, or add --check for read-only verification.
import { readFileSync, writeFileSync } from 'node:fs';

const root = new URL('../../', import.meta.url);
const data = path => readFileSync(new URL(path, root), 'utf8').replaceAll('\r\n','\n');

// Shared primitives. Coordinates are SVG viewBox units. Each plate is one editable page.
const ink='#172f49', fine='#4b6277', rule='#c4d1dc', white='#ffffff',
      blue='#175ca3', azure='#e7f1fc', green='#056f68', mint='#e2f5ef',
      orange='#a5520b', gold='#fff1d9', purple='#714692', lilac='#f1eafa',
      pale='#f5f8fb';
function sheet(name,h,title,alt) {
  const width=1080, items=[];
  const rect=(x,y,w,h,fill=white,stroke=rule,sw=1.5,r=5,dash=false,tip='')=>
    items.push({type:'rect',x,y,w,h,fill,stroke,sw,r,dash,tip});
  const text=(x,y,s,size=18,weight=400,color=ink,anchor='middle')=>
    items.push({type:'text',x,y,s:String(s),size,weight,color,anchor});
  const left=(x,y,s,size,weight,color)=>text(x,y,s,size,weight,color,'start');
  const right=(x,y,s,size,weight,color)=>text(x,y,s,size,weight,color,'end');
  const line=(points,color=ink,sw=2,arrow=true,dash=false)=>
    items.push({type:'line',points,color,sw,arrow,dash});
  const wire=(x,y,u,v,color=ink,sw=2.3,dash=false)=>line([[x,y],[u,v]],color,sw,true,dash);
  const bar=(x,y,u,v,color=rule,sw=1.5,dash=false)=>line([[x,y],[u,v]],color,sw,false,dash);
  const dot=(x,y,r=4,fill=ink,stroke=fill,sw=1)=>items.push({type:'dot',x,y,r,fill,stroke,sw});
  const panel=(x,y,letter,label)=>{
    rect(x,y,27,27,ink,ink,0,4);
    text(x+13.5,y+14,letter,18,700,white);
    left(x+39,y+14,label,21,700);
  };
  const box=(x,y,w,h,a,b='',bg=azure,c=blue,sz=18)=>{
    rect(x,y,w,h,bg,c,1.8,5);
    text(x+w/2,y+h/2-(b?11:0),a,sz,700,c);
    if(b) text(x+w/2,y+h/2+12,b,16,400,ink);
  };
  const mem=(x,y,w,h,a,b)=>{
    rect(x+8,y-8,w,h,mint,green,1.5,3);
    rect(x+4,y-4,w,h,mint,green,1.5,3);
    box(x,y,w,h,a,b,mint,green);
  };
  const sum=(x,y)=>{
    dot(x,y,15,white,ink,2);bar(x-7,y,x+7,y,ink,2.2);bar(x,y-7,x,y+7,ink,2.2);
  };
  return {name,width,h,title,alt,items,rect,text,left,right,line,wire,bar,dot,panel,box,mem,sum};
}

function render(p) {
  const {name,width,h,title,alt,items}=p;
  const enc=s=>String(s).replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;');
  const svg=['<svg xmlns="http://www.w3.org/2000/svg" width="'+width+'" height="'+h+'" viewBox="0 0 '+width+' '+h+'" role="img" aria-labelledby="title desc">',
    '<title id="title">'+enc(title)+'</title><desc id="desc">'+enc(alt)+'</desc>',
    '<rect width="100%" height="100%" fill="white"/>',
    '<g font-family="Arial, Liberation Sans, DejaVu Sans, sans-serif" stroke-linejoin="round">'];
  const xml=['<mxfile host="drawio"><diagram name="'+enc(title)+'" id="'+name+'"><mxGraphModel pageWidth="'+width+'" pageHeight="'+h+'" grid="0" background="#ffffff"><root><mxCell id="0"/><mxCell id="1" parent="0"/>'];
  let id=1;
  function vertex(x,y,w,h,style,label=''){
    xml.push('<mxCell id="'+(++id)+'" parent="1" vertex="1" value="'+enc(label)+'" style="html=1;'+style+'"><mxGeometry x="'+x+'" y="'+y+'" width="'+w+'" height="'+h+'" as="geometry"/></mxCell>');
  }
  for(const o of items){
    const {type,x,y,w,h,fill,stroke,sw,r,color,dash,points}=o;
    const d=dash?' stroke-dasharray="7 5"':'';
    const common='fill="'+fill+'" stroke="'+stroke+'" stroke-width="'+sw+'"'+d;
    const native='fillColor='+fill+';strokeColor='+(sw?stroke:'none')+';strokeWidth='+sw+';dashed='+(dash?1:0)+';';
    if(type==='rect'){
      svg.push('<rect x="'+x+'" y="'+y+'" width="'+w+'" height="'+h+'" rx="'+r+'" '+common+'>'+(o.tip?'<title>'+enc(o.tip)+'</title>':'')+'</rect>');
      vertex(x,y,w,h,native+'rounded='+(r?1:0)+';absoluteArcSize=1;arcSize='+2*r+';');
    }else if(type==='dot'){
      svg.push('<circle cx="'+x+'" cy="'+y+'" r="'+r+'" '+common+'/>');
      vertex(x-r,y-r,2*r,2*r,'ellipse;'+native);
    }else if(type==='text'){
      svg.push('<text x="'+x+'" y="'+(y+o.size*.345).toFixed(2)+'" fill="'+color+'" font-size="'+o.size+'" font-weight="'+o.weight+'" text-anchor="'+o.anchor+'">'+enc(o.s)+'</text>');
      const width=Math.min(1080,Math.ceil(o.size*(o.s.length*.6+.8)));
      const align={start:'left',middle:'center',end:'right'}[o.anchor];
      const fit=Math.min(width,align==='left'?1080-x:align==='right'?x:2*Math.min(x,1080-x));
      vertex(x-(align==='center'?fit/2:align==='right'?fit:0),y-o.size*.65,fit,o.size*1.3,
        'text;strokeColor=none;fillColor=none;spacing=0;whiteSpace=nowrap;align='+align+';verticalAlign=middle;fontFamily=Arial;fontColor='+color+';fontStyle='+(o.weight===700?1:0)+';fontSize='+o.size+';',o.s);
    }else{
      const a=points.at(-2),b=points.at(-1);
      const l=Math.hypot(b[0]-a[0],b[1]-a[1]),u=(b[0]-a[0])/l,v=(b[1]-a[1])/l;
      if(!l || (o.arrow&&l<9))throw Error('Short path '+name+' '+points);
      const head=o.arrow?9:0,pt=(i,j)=>[b[0]-u*i+v*j,b[1]-v*i-u*j].map(k=>+k.toFixed(2));
      svg.push('<polyline points="'+points.slice(0,-1).concat([pt(head*.75,0)]).join(' ')+'" stroke="'+color+'" stroke-width="'+sw+'" fill="none"'+d+'/>');
      if(o.arrow)svg.push('<polygon points="'+[pt(head,4.4),b,pt(head,-4.4)].join(' ')+'" fill="'+color+'"/>');
      const point=([x,y],what='')=>'<mxPoint x="'+x+'" y="'+y+'"'+(what?' as="'+what+'Point"':'')+'/>';
      xml.push('<mxCell id="'+(++id)+'" edge="1" parent="1" style="html=1;rounded=0;strokeWidth='+sw+';strokeColor='+color+';dashed='+(dash?1:0)+';endArrow='+(o.arrow?'block':'none')+';endFill=1;"><mxGeometry relative="1" as="geometry">'+point(points[0],'source')+(points.length>2?'<Array as="points">'+points.slice(1,-1).map(q=>point(q)).join('')+'</Array>':'')+point(b,'target')+'</mxGeometry></mxCell>');
    }
  }
  return {svg:svg.join('\n')+'\n</g></svg>\n',drawio:xml.join('\n')+'\n</root></mxGraphModel></diagram></mxfile>\n'};
}

function soc(){
  const p=sheet('soc',546,'Stories260K SoC | the three clock domains',
    'The host sends configuration, commands and input tokens through three FIFOs. Two FIFOs return tokens and logits. The gated decoder accesses 61 SRAMs. March testing has its own 16 SRAMs.');
  const {rect,text,left,right,bar,line,wire,box,mem,dot}=p;
  const zone=(x,w,c,bg,label,period)=>{
    rect(x,17,w,411,bg,rule,1.4,8);
    left(x+17,45,label,20,700,c);right(x+w-17,45,period,16,400,c);
    bar(x+17,66,x+w-17,66,c,1.3);
  };
  zone(16,272,blue,'#f3f8fe','HOST','5 ns');
  zone(306,232,fine,pale,'CDC FIFO','bits × depth');
  zone(556,508,green,'#f1faf7','CORE','2.5 ns');
  rect(831,91,207,307,white,green,2,7);
  text(934.5,116,'Stories260K',21,700,green);
  text(934.5,140,'5-layer decoder',17);
  for(let i=0;i<4;i++){
    rect(849+44*i,166,38,34,azure,blue,1.5,3);
    text(868+44*i,183,'R'+i,16,700,blue);
  }
  text(934,220,'4 MAC rows',17,700,blue);
  bar(850,241,1019,241);
  mem(853,267,155,51,'Model SRAM','37 macros');
  mem(853,340,155,45,'KV + ECC','24 macros');
  const lanes=[
    ['AXI4-Stream','128-bit DMA + ECC','163 × 16','Weight image','SECDED + CRC-32'],
    ['AXI4-Lite','35 control registers','30 × 8','Command','Length / EOS'],
    ['Prompt queue','Token input','20 × 16','Prompt','Input ID'],
    ['Token readback','Status + position','20 × 16','Token','ID + pos + flags'],
    ['Score readback','Full vocabulary','41 × 16','Logit','9-bit ID + 32-bit score']
  ];
  lanes.forEach(([a,b,n,tag,c],i)=>{
    const y=110+68*i,rev=i>=3,col=rev?purple:blue;
    rect(34,y-26,231,52,white,rev?'#c3aed7':'#aec8e2',1.4,4);
    left(48,y-10,a,18,700,col);left(48,y+11,b,16);
    rect(328,y-24,188,48,white,rule,1.3,4);
    for(let j=0;j<4;j++)rect(340+11*j,y-12,8,24,(j<2)!==rev?col:rev?lilac:azure,col,1,0);
    text(447,y,n,18,700,col);
    if(rev){wire(328,y,265,y,col,2.6);wire(592,y,516,y,col,2.6);wire(831,y,785,y,col,2.6);}
    else {wire(265,y,328,y,col,2.6);wire(516,y,592,y,col,2.6);wire(785,y,831,y,col,2.6);}
    text(688.5,y-10,tag,18,700,col);text(688.5,y+12,c,16);
    if(i<4)bar(596,y+34,781,y+34,'#cadfd9',1);
  });
  rect(16,445,272,84,gold,'#dbaa74',1.4,6);
  left(33,470,'TCK',19,700,orange);right(270,470,'20 ns',16,400,orange);
  left(33,501,'JTAG TAP',18,700);right(270,501,'1149.1',16,400,fine);
  wire(288,489,408,489,orange,2,true);
  text(348,471,'Test CDC',16,700,orange);
  box(408,458,156,62,'March C−','4 test banks',gold,orange);
  wire(564,489,610,489,green);
  mem(610,459,158,60,'MBIST SRAM','16 dedicated');
  box(826,458,102,62,'DVFS','PVT',gold,orange);
  wire(928,489,961,489,orange,2,true);
  box(961,458,89,62,'ICG','Clock',gold,orange);
  wire(1005,458,1005,398,orange,2,true);
  return p;
}

function decoder(){
  const p=sheet('decoder',544,'Token execution | five passes over one datapath',
    'Pre-normalized attention and feed-forward branches each add a residual. The same four MAC rows run all matrix operations. The head streams each score and returns the chosen token to the embedding lookup.');
  const {rect,text,left,right,bar,line,wire,box,mem,dot,sum,panel}=p;
  panel(22,17,'a','One Transformer layer');
  right(1058,31,'Shared hardware   ·   layers 0–4',17,700,fine);
  rect(18,62,1044,246,pale,rule,1.5,7);
  const y=160;
  left(36,y,'x',22,700);wire(55,y,106,y);dot(76,y);
  box(106,131,116,58,'RMSNorm','64 values');
  wire(222,y,253,y);
  box(253,131,105,58,'Q / K / V','INT8');
  wire(358,y,391,y);
  box(391,131,101,58,'RoPE','Q, K');
  wire(492,y,526,y);
  box(526,131,161,58,'Flash Decode','4 groups');
  wire(687,y,719,y);
  box(719,131,91,58,'O','64 out');
  wire(810,y,844,y);sum(859,y);
  line([[76,y],[76,94],[859,94],[859,145]],purple,2.3);
  text(451,82,'Attention residual',16,700,purple);
  line([[306,189],[306,219],[578,219],[578,230]],green,2);
  line([[475,189],[475,201],[616,201],[616,230]],green,2);
  text(509,146,'Q',15,700,blue);text(509,187,'K',15,700,green);
  text(390,205,'V bypasses RoPE',15,700,green);
  mem(556,238,141,51,'KV cache','16 ECC lanes');
  wire(655,230,655,189,green);
  line([[874,y],[989,y],[989,261],[951,261]]);
  dot(989,198);line([[989,198],[1028,198],[1028,337],[128,337],[128,276]],purple,2.3);
  text(561,353,'Feed-forward residual',16,700,purple);
  box(824,234,127,54,'RMSNorm','64 values');
  wire(824,261,799,261);
  box(722,234,77,54,'Gate','+ Up',azure,blue,17);
  line([[722,261],[713,261],[713,300],[503,300],[503,261],[476,261]]);
  box(337,234,139,54,'SwiGLU','172 active');
  wire(337,261,305,261);box(183,234,122,54,'Down','64 out');
  wire(183,261,143,261);sum(128,261);
  wire(113,261,72,261);text(51,261,'x′',21,700);
  panel(22,381,'b','Token loop');
  right(1056,394,'KV state persists across positions',16,400,fine);
  box(25,432,134,56,'Token ID','9 bits',lilac,purple);
  wire(159,460,198,460);
  box(198,432,154,56,'Embedding','64 × Q16.16',mint,green);
  wire(352,460,390,460);
  box(390,432,165,56,'Layer × 5','as in (a)');
  wire(555,460,593,460);
  box(593,432,185,56,'Norm + head','INT8 or INT10');
  wire(778,460,819,460);
  box(819,432,126,56,'Argmax','512 scores',lilac,purple);
  wire(945,460,983,460,purple);text(1020,460,'Token',17,700,purple);
  line([[882,488],[882,521],[92,521],[92,488]],purple,2.2);
  rect(333,505,310,30,white,white,0);
  text(488,521,'On-chip feedback during generation',16,700,purple);
  return p;
}

function weights(){
  const p=sheet('weights',536,'Fixed projection | area and issue cost',
    'One real 16 by 64 query slice. A numerical example shows common subexpression elimination. Four routed 130 nm designs differ in both die area and cycles.');
  const {rect,text,left,right,bar,line,wire,box,dot,panel,sum}=p;
  const m=JSON.parse(data('results/taalas_20261218_weight_arch_sg13g2.json'));
  panel(22,17,'a','Layer 0 query projection');
  panel(544,17,'b','Sharing an adder');
  right(1055,31,'Illustrative coefficients',16,400,fine);
  bar(516,17,516,243);
  rect(24,77,192,100,azure,blue,1.4,0);
  for(let i=1;i<16;i++)bar(24,77+i*6.25,216,77+i*6.25,'#98bce0',.8);
  for(let i=1;i<64;i++)bar(24+i*3,77,24+i*3,177,'#98bce0',.65);
  rect(24,77,192,6.25,blue,blue,0,0);
  text(120,62,'64 inputs',16,700,blue);
  text(120,195,'16 output rows',16,700,blue);
  wire(216,127,254,127,blue);
  left(272,86,'Zero coefficients',18,700);
  for(let [i,label,count,c] of [[0,'INT8',m.int8_zeros,fine],[1,'3b + 6b',m.hc1_3b6b_zeros,blue]]){
    const y=115+i*51;
    left(272,y,label,17,700,c);right(490,y,count+' / 1,024',16,400,c);
    rect(272,y+15,218,10,'#e2e9f0',rule,0,0);
    rect(272,y+15,+(218*count/1024).toFixed(2),10,c,c,0,0);
  }
  left(24,230,'1,024 fixed coefficients per matrix slice',17,400,fine);
  left(555,92,'x₀',19,700);left(555,146,'x₁',19,700);
  line([[585,92],[658,92],[658,104]]);
  line([[585,146],[658,146],[658,134]]);
  sum(658,119);bar(673,119,722,119,blue,2.5);dot(722,119,4,blue);
  text(705,100,'s',19,700,blue);
  line([[722,119],[722,81],[770,81]],blue,2.4);
  line([[722,119],[722,165],[770,165]],blue,2.4);
  box(770,59,110,44,'s + x₂','',azure,blue,18);
  box(770,143,110,44,'2s − x₃','',azure,blue,18);
  wire(880,81,942,81);wire(880,165,942,165);
  left(956,81,'y₀',21,700);left(956,165,'y₁',21,700);
  left(554,230,'Compute s = x₀ + x₁ once. Reuse it in two rows.',17,400,fine);
  bar(22,253,1058,253);
  panel(22,270,'c','Routed area for the same 16 × 64 shape');
  right(1058,284,'IHP SG13G2   ·   130 nm',17,700,fine);
  const names={arch2_mask_rom_mac:'Mask ROM + MAC',arch3_fixed_lut4_mac:'Fixed LUT4 + MAC',arch5b_hc1_3b6b_cse:'3b + 6b CSE',arch1_sram_mac:'SRAM + MAC'};
  const x=298,k=150;
  for(let tick=0;tick<=3;tick++){
    text(x+tick*k,325,tick,16,400,fine);
    bar(x+tick*k,341,x+tick*k,507,tick===0?fine:rule,1.2,tick!==0);
  }
  left(31,325,'Implementation',17,700);
  right(904,325,'Die (mm²)',17,700);right(1052,325,'Cycles',17,700);
  if(m.architectures.length!==4)throw Error('Unexpected architecture count');
  for(let [i,a] of m.architectures.entries()){
    if(!names[a.name]||a.pnr.drc_violations!==0)throw Error(a.name);
    const y=361+42*i,v=a.pnr.die_area_um2/1e6,c=a.name.startsWith('arch5b')?blue:'#607d96';
    left(31,y,names[a.name],18,700,c);
    rect(x,y-10,+(v*k).toFixed(2),20,c,c,0,1);
    right(904,y,v.toFixed(4),18,700,c);right(1052,y,a.cycles_per_16x64,18,700,c);
  }
  return p;
}

function memory(){
  const p=sheet('memory',636,'ASAP7 | seventy-seven physical SRAM macros',
    'A to-scale placement from soc_macros.tsv. Weight storage lies across the top, KV banks along the bottom. Each of four separate MBIST banks spans two byte lanes and two depths.');
  const {rect,text,left,right,bar,line,wire,box,dot,panel}=p;
  const dims={fakeram_2048x128:[66.50,166.60],fakeram_512x128:[66.50,42],
    fakeram7_256x32:[8.36,42],fakeram7_2048x39:[20.33,166.6]};
  const roles=[
    ['Weights + head',blue,16],['KV cache',green,24],['Lookup tables',purple,21],['March test',orange,16]];
  const rows=data('pnr/asap7/soc_macros.tsv').trim().split('\n').map(s=>s.split('\t'));
  const use=[0,0,0,0];
  panel(20,17,'a','Macro placement');
  right(526,31,'1,080 × 1,080 µm',17,700,fine);
  const z=504/1080, x0=22, y0=62;
  rect(x0,y0,504,504,white,ink,2,0);
  rect(x0+z*10.8,y0+z*10.8,z*1058.4,z*1058.4,pale,rule,1,0,true);
  for(const [name,master,X,Y,ori] of rows){
    const [w,h]=dims[master];
    const i=name.includes('kv_group')?1:name.startsWith('gen_mbist')?3:name.includes('.rows[')?0:2;
    const x=x0+z*X/1000,y=y0+504-z*(Y/1000+h);
    if(x<x0||y<y0||x+w*z>x0+504||y+h*z>y0+504)throw Error('Out of bounds');
    use[i]++;
    rect(+x.toFixed(2),+y.toFixed(2),+(w*z).toFixed(2),+(h*z).toFixed(2),roles[i][1],roles[i][1],0,0,false,name+' | '+master+' | '+ori);
    const edge=x+(ori==='MY'?w*z-1.3:1.3);
    bar(+edge.toFixed(2),+(y+1).toFixed(2),+edge.toFixed(2),+(y+h*z-1).toFixed(2),white,1.1);
  }
  if(roles.some((r,i)=>r[2]!==use[i]))throw Error('Update macro inventory');
  text(274,291,'Standard cells',18,700,fine);
  text(274,316,'unplaced',16,400,fine);
  for(let i=0;i<4;i++){
    const mid=22+z*(25.38+87.48*(3*i+1)+33.25);
    bar(mid-54,574,mid+54,574,green,1.5);
    text(mid,588,'KV '+i,16,700,green);
  }
  left(22,615,'0',16,400,fine);
  bar(42,615,42+z*200,615,ink,3);
  for(let x of [42,42+z*200])bar(x,610,x,620,ink,2);
  left(146,615,'200 µm',16,400,fine);right(526,615,'White edge = pin side',16,400,fine);
  panel(564,17,'b','Physical inventory');
  let x=564;
  for(const [i,[label,c,n]] of roles.entries()){
    const w=492*use[i]/rows.length;
    rect(+x.toFixed(2),62,+(w-1).toFixed(2),36,c,c,0,0);
    text(+(x+w/2).toFixed(2),80,use[i],18,700,white);
    const lx=564+(i%2)*246,ly=124+Math.floor(i/2)*33;
    rect(lx,ly-8,16,16,c,c,0,2);
    left(lx+26,ly,label,17,700,c);
    x+=w;
  }
  bar(564,182,1056,182);
  left(564,207,'61 inference macros',18,700);right(1056,207,'16 dedicated to test',18,700,orange);
  panel(564,251,'c','Inside one MBIST bank');
  right(1056,265,'× 4 banks',17,700,orange);
  rect(564,294,492,253,'#fffbf4','#ddbd92',1.4,6);
  text(810,319,'Logical bank   ·   4,096 × 16',20,700,orange);
  text(803,355,'High byte',17,700);text(964,355,'Low byte',17,700);
  for(let i=0;i<2;i++){
    const y=371+i*68;
    left(581,y+16,'A[11] = '+i,17,700,fine);
    left(581,y+39,i?'2,048–4,095':'0–2,047',16,400,fine);
    for(let j=0;j<2;j++){
      const x=727+161*j;
      rect(x,y,149,56,white,orange,1.5,4);
      text(x+74.5,y+17,'2,048 × 39',17,700,orange);
      rect(x+12,y+33,125,12,'#e2e6e9',rule,0,1);
      rect(x+12,y+33,+(125*8/39).toFixed(2),12,orange,orange,0,1);
    }
  }
  rect(584,513,17,12,orange,orange,0,1);left(609,519,'8 bits used',16);
  rect(761,513,17,12,'#e2e6e9',rule,1,1);left(786,519,'31 padding bits',16);
  left(564,578,'Byte enables preserve the upper byte on partial writes.',17,400,fine);
  return p;
}

function fabric(){
  const p=sheet('fabric',594,'Scale studies | two independent multi-die experiments',
    'The HC1 partition test runs eight layer tiles per die and preserves the first four KV slots. The HC2 digital model forwards a flit separately from SRAM, routing and MXFP4 results.');
  const {text,left,right,bar,line,wire,box,rect,dot,panel}=p;
  const j=JSON.parse(data('results/taalas_20261218_multidie4x8_depth1024.json'));
  const t=j.topology,m=j.dynamic_uvm_metrics;
  if(t.dies!==4||t.layers_per_die!==8||t.attention_sink_pos!==4||t.kv_context_depth!==1024||m.c2c_link_transfers.some(n=>n!==1105))throw Error('Update partition study');
  panel(22,17,'a','HC1 partition test');
  right(1056,31,t.users+' users   ·   '+t.total_layers+' layer tiles   ·   '+t.kv_context_depth.toLocaleString('en-US')+' KV slots / user',17,700,fine);
  for(let i=0;i<4;i++){
    const x=24+268*i;
    rect(x,65,226,89,pale,'#94aec9',1.6,4);
    left(x+12,88,'Die '+i,18,700,blue);
    right(x+214,88,'L'+8*i+'–'+(8*i+7),16,700);
    for(let k=0;k<8;k++)rect(x+13+k*25,110,22,29,azure,blue,1.35,2);
    if(i<3)wire(x+226,110,x+268,110,blue,2.6);
  }
  left(24,183,'KV address after position 1,025',17,700);
  right(1056,183,'User 63   ·   token positions in physical slots',16,400,fine);
  const vals=['0','1','2','3','1024','1025','6','7','8','…','1022','1023'];
  vals.forEach((s,i)=>{
    const x=24+i*86,c=i<4?orange:i<6?purple:green;
    rect(x,202,80,34,i<4?gold:i<6?lilac:mint,c,1.4,3);
    text(x+40,219,s,17,700,c);
  });
  text(193,259,'Sink slots 0–3 stay fixed',16,700,orange);
  line([[1010,236],[1010,265],[408,265],[408,236]],purple,2,true);
  rect(564,252,297,26,white,white,0);
  text(712,265,'Wrap from slot 1,023 to slot 4',16,700,purple);
  bar(22,292,1058,292);
  panel(22,313,'b','HC2 cluster model');
  right(1056,327,'One digital hop   ·   replicated four times',17,700,fine);
  box(24,384,148,62,'Hop FIFO','8 entries');
  wire(172,415,241,415,blue);
  box(241,384,150,62,'Issue','Flit + context');
  wire(391,415,467,415,blue);
  box(467,384,142,62,'Fault gate','DED → zero',gold,orange);
  wire(609,415,673,415,blue);
  box(673,384,184,62,'C2C + replay','88-bit frame',lilac,purple);
  wire(857,415,913,415,blue);
  box(913,384,143,62,'Receive','64-bit flit');
  line([[980,384],[980,361],[777,361],[777,384]],purple,1.8,true,true);
  rect(806,346,148,27,white,white,0);
  text(880,359,'ACK / NACK',16,700,purple);
  bar(316,446,316,471,ink,2);bar(129,471,631,471,ink,2);dot(316,471,3);
  for(let x of [129,376,631])wire(x,471,x,503);
  box(22,503,214,64,'SRAM fabric','4 ports × 16 banks',mint,green);
  box(274,503,204,64,'MoE / MLA','Expert selection');
  box(514,503,234,64,'MXFP4 lanes','FP32 results');
  wire(748,535,804,535,blue);
  left(818,525,'Side outputs',18,700,blue);
  left(818,548,'Separate from the flit',16,400,fine);
  return p;
}

function reference(){
  const p=sheet('reference',424,'Two public design examples | conceptual redraw',
    'On the left, three candidate products supply five coefficient positions. On the right, fixed model parameters and trainable adapter parameters feed an inference engine. These are independent examples.');
  const {text,left,right,bar,line,wire,box,rect,dot,panel,mem}=p;
  panel(22,18,'a','Selection by weight code');
  panel(618,18,'b','Parameter storage');
  bar(590,20,590,400);
  left(22,75,'Scalar x',17,700);
  wire(96,75,138,75);
  box(138,51,140,48,'Candidates','',azure,blue);
  line([[208,99],[208,125],[128,125],[128,151]],blue);
  bar(208,125,371,125,blue,2);
  wire(249,125,249,151,blue);
  wire(371,125,371,151,blue);
  dot(208,125,3,blue);dot(249,125,3,blue);
  const xs=[128,249,371],ys=[198,237,276,315,354],idx=[0,2,2,1,0],terms=['−x','0','2x'];
  for (let i=0;i<3;i++){
    rect(xs[i]-33,151,66,34,azure,blue,1.4,4);
    text(xs[i],168,terms[i],17,700,blue);
    bar(xs[i],185,xs[i],369,blue,2);
  }
  text(55,167,'Code',16,700,green);text(511,167,'Product',16,700);
  ys.forEach((y,j)=>{
    rect(24,y-8,62,28,mint,green,1.2,4);text(55,y+6,idx[j],16,700,green);
    bar(86,y+6,xs[idx[j]],y+6,green,1.6,true);
    wire(xs[idx[j]],y+6,477,y+6,ink,2);
    dot(xs[idx[j]],y+6,5,ink);
    text(511,y+6,terms[idx[j]],18,700);
  });
  left(23,396,'●  Selected candidate',16,700,ink);
  right(558,396,'Dashed lines carry codes',16,400,green);
  mem(631,93,177,67,'Model core','Base parameters');
  mem(857,93,178,67,'Fine-tuning','Adapter values');
  wire(720,160,720,222,green);wire(946,160,946,222,green);
  box(686,222,302,65,'Inference engine','Uses both parameter sets');
  left(619,255,'Input',16,700);wire(662,255,686,255);
  wire(837,287,837,334);text(837,353,'Model output',18,700);
  text(837,395,'Functional split only',16,400,fine);
  return p;
}

for (const build of [soc, decoder, weights, memory, fabric, reference]) {
  const p = build();
  const outputs = render(p);
  for (const [extension, value] of Object.entries(outputs)) {
    const file = 'docs/figures/' + p.name + '.' + extension;
    if (process.argv.includes('--check')) {
      if (data(file) !== value) throw Error('Stale drawing ' + file);
    } else {
      writeFileSync(new URL(file, root), value);
    }
  }
}
