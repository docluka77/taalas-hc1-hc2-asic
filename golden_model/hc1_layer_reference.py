"""Integer, transaction-level model for the default HC1 layer chain.
It reads no simulation data. Cold vectors use empty KV slots. Context vectors maintain a separate history per layer and user.
All layers see the preceding reference flit's 96 payload bits.
"""
import argparse
from pathlib import Path
from functools import lru_cache

def field(x, offset, width):
    return (x >> offset) & ((1 << width)-1)

def signed(x, width):
    top=1 << (width-1)
    return ((x+top) % (2*top))-top

def clip(x, width=16):
    return max(-(1 << (width-1)), min((1 << (width-1))-1, x))

def pack(values):
    return sum((v & 65535) << (16*i) for i,v in enumerate(values))

@lru_cache(None)
def rom(seed, bank, row):
    state=(seed ^ (bank*0x9e3779b9) ^ (row*0x85ebca6b)) & 0xffffffff
    state=state or 0x5441414c
    word=0
    for i in range(16):
        feedback=(state ^ (state>>1) ^ (state>>21) ^ (state>>31)) & 1
        state=((state<<1) | feedback) & 0xffffffff
        word |= state << (32*i)
    return word

def shift(x,n):
    return x>>n if n>=0 else x<<(-n)

def norm(x):
    # Each 16-lane chunk is presented twice to the 32-element RMS engine.
    variance=sum(v*v for v in x)//16+4
    half=(variance.bit_length()-16)//2
    m=max(8192,min(32767,shift(variance,2+2*half)))
    seeds=(22486,21233,20170,19251,18448,17737,17102,16531,15900,15015,14266,13620,13056,12556,12110,11708)
    index=8+((m>>11)&7) if m>=16384 else ((m>>10)&7)
    a=seeds[index]
    for _ in range(2):
        aa=(a*a+8192)>>14
        err=max(1,49152-((m*aa+8192)>>14))
        a=min(65535,(a*err+16384)>>15)
    inv=max(1,min(65535,shift(a,6+half)))
    scaled=[(v*inv+128)>>8 for v in x]
    return [clip((a*(248+(i^1))+128)>>8) for i,a in enumerate(scaled)]

def project(x, seed, bank):
    word=rom(seed,bank,0)
    activation=[signed(v>>4,8) for v in x]
    output=[]
    for lane in range(16):
        total=sum(a*signed(field(word,3*((16*lane+i)%64),3),3) for i,a in enumerate(activation))
        for k in range(4):
            slot=(4*lane+k)%8
            index=field(word,240+6*slot,6)%16
            total+=activation[index]*signed(field(word,192+6*slot,6),6)
        output.append(clip(total))
    return output

def silu(x):
    knots=(10,29,82,220,590,1553,3906,8811,16384,23957,28862,31215,32178,32548,32686,32739,32758)
    if x<=-2048: return 0
    if x>=2048: return x
    j,f=divmod(x+2048,256)
    sig=knots[j]+((knots[j+1]-knots[j])*f+128)//256
    return (x*sig+16384)>>15

def rotate(vector, position):
    if not position:
        return list(vector)
    import math
    frequencies = [round(2**32 / math.tau * 500000**(-i/32)) for i in range(8)]
    quarter_wave = (0,3212,6393,9512,12539,15446,18204,20787,23170,
                    25329,27245,28898,30273,31356,32137,32609,32768)
    def sine(phase):
        quadrant, offset = divmod(phase % 65536, 16384)
        x = 16384-offset if quadrant % 2 else offset
        segment, frac = divmod(x,1024)
        value = quarter_wave[segment]
        if frac:
            value += ((quarter_wave[segment+1]-value)*frac+512)//1024
        return -value if quadrant>=2 else value
    result = []
    for i,freq in enumerate(frequencies):
        phase=(position*freq+32768)>>16
        si,co=sine(phase),sine(phase+16384)
        a,b=vector[2*i:2*i+2]
        result.extend([clip((a*co-b*si+16384)//32768),clip((a*si+b*co+16384)//32768)])
    return result

def exp2_q15(score):
    if score>=0: return 32768
    if score < -3840: return 0
    base=(32768,34219,35734,37316,38968,40693,42495,44376,
          46341,48393,50535,52773,55109,57549,60097,62757)
    slope=(91,95,99,103,108,113,118,123,128,134,140,146,152,159,166,173)
    octave,frac=divmod(score,256)
    idx,delta=divmod(frac,16)
    return (base[idx]+delta*slope[idx]) >> -octave

def attention(qkv, history):
    def unpack_quant(word):
        return [min(127,16*field(word,4*i,4))*16 for i in range(16)]
    q=rotate(qkv,len(history))
    history.append((unpack_quant(pack(q)),unpack_quant(pack(qkv)>>64)))
    for i,(key,value) in enumerate(history):
        dot=sum(x*y for x,y in zip(q,key))
        score=(dot*92)//65536
        if i==0:
            maximum,den,acc=score,32768,[v*32768 for v in value]
            continue
        new_max=max(maximum,score)
        alpha=exp2_q15(maximum-new_max)
        beta=exp2_q15(score-new_max)
        den=((den*alpha+16384)//32768)+beta
        acc=[(a*alpha+16384)//32768+v*beta for a,v in zip(acc,value)]
        maximum=new_max
    return [clip((a+den//2)//den) for a in acc]

def layer(payload,index,history=None,attention_fn=attention):
    x=[signed(field(payload,16*i,16),16) for i in range(16)]
    seed=0x5441414c+index
    n1=norm(x)
    qkv=project(n1,seed,0)
    att=attention_fn(qkv,[] if history is None else history)
    out_proj=project(att,seed,1)
    residual=[clip(a+b) for a,b in zip(x,out_proj)]
    n2=norm(residual)
    gate=project(n2,seed,2)
    had=[clip((silu(a)*b+128)>>8) for a,b in zip(gate,n2)]
    # The down MAC consumes its coefficient row eight ROM clocks after row zero.
    weights=rom(seed,2,8)
    out=[]
    for lane in range(16):
        down=sum(v*signed(field(weights,3*((16*lane+i)%64),3),3) for i,v in enumerate(had))
        out.append(clip(residual[lane]+clip(down)))
    return [pack(v) for v in (x,n1,qkv,att,residual,n2,gate,had,out)]

def sample_token(packed, slot):
    scores = norm([signed(packed >> (16*i),16) for i in range(16)])
    winner = max(range(16), key=scores.__getitem__)
    return ((slot << 16) | ((scores[winner] & 4095) << 4) | winner) ^ 256


def write(path,depth,count,offset=0,warm=False,users=8,feedback_seed=None,attention_models=None,first_slot=0,slot_feedback=False,
          full_id=False,token_ids=None):
    if token_ids is not None and (len(token_ids)!=count or offset or feedback_seed is not None or slot_feedback
                                  or any(not 0<=t<2**20 for t in token_ids)):
        raise ValueError("invalid directed token stream")
    if users<1 or users>8: raise ValueError("users must be in 1..8")
    if feedback_seed is not None and (not warm or users != 1):
        raise ValueError("feedback requires a single warm context")
    if not 0 <= first_slot < 8: raise ValueError("slot must fit the hardware context ID")
    if slot_feedback and (not warm or users != 8 or offset or feedback_seed is not None):
        raise ValueError("slot feedback requires eight warm streams starting at zero")
    next_ids = [(0x35+73*i)%256 for i in range(8)]
    token = feedback_seed
    histories = [[[] for slot in range(8)] for index in range(depth)]
    with path.open('w') as f:
        for t in range(offset,offset+count):
            if feedback_seed is None:
                token = token_ids[t] if token_ids is not None else (0x35+t*73)%256
            slot=(first_slot+t%users)%8
            if slot_feedback:
                token = next_ids[slot]
            row_bits=18 if full_id else 6
            data=rom(0x5441e000,(token>>row_bits)&3,token%(1<<row_bits)) % (1<<96)
            for l in range(depth):
                stages=layer(data,l,histories[l][slot] if warm else None,
                             attention_models[l] if attention_models is not None else attention)
                header=(0x20<<18)|(l<<12)|((l+1)<<6)|slot
                crc=0x5a^(header&255)^((header>>8)&255)^((header>>16)&255)
                data=stages[-1] % (1<<96)
                packet=(header<<104)|(crc<<96)|data
                print(token,slot,l,*('%064x'%v for v in stages),'%032x'%packet,file=f)
            if slot_feedback:
                next_ids[slot] = sample_token(stages[-1],slot if depth==32 else 0)
            if feedback_seed is not None:
                token = sample_token(stages[-1], slot)

if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('path',type=Path)
    parser.add_argument('--depth',type=int,required=True)
    parser.add_argument('--tokens',type=int,default=16)
    parser.add_argument('--offset',type=int,default=0)
    parser.add_argument('--warm',action='store_true')
    parser.add_argument('--users',type=int,default=8)
    args=parser.parse_args()
    write(args.path,args.depth,args.tokens,args.offset,args.warm,args.users)
