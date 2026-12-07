"""Two independent numerical decoders. Neither consumes the exported hardware image."""
import math
from pathlib import Path

import numpy as np
import torch
import torch.nn.functional as F

D = 65536
BASE = np.array([32768,34219,35734,37316,38968,40693,42495,44376,
                 46341,48393,50535,52773,55109,57549,60097,62757],dtype=np.int64)
SLOPE = np.array([91,95,99,103,108,113,118,123,128,134,140,146,152,159,166,173])


def exp_table():
    x = -np.arange(3842,dtype=np.int64)
    index = (x//16)%16
    table = (BASE[index]+SLOPE[index]*(x%16)) >> -(x//256)
    table[-1] = 0
    return table


EXP = exp_table()


def checkpoint(path):
    with Path(path).open('rb') as f:
        if np.fromfile(f,dtype='<i4',count=7).tolist()!=[64,172,5,8,4,512,512]:
            raise ValueError('geometry')
        def take(*shape):
            return np.fromfile(f,dtype='<f4',count=int(np.prod(shape))).reshape(shape)
        p = dict(emb=take(512,64),attnorm=take(5,64),q=take(5,64,64),
                 k=take(5,32,64),v=take(5,32,64),o=take(5,64,64),
                 ffnnorm=take(5,64),gate=take(5,172,64),down=take(5,64,172),
                 up=take(5,172,64),norm=take(64))
        if len(f.read())!=4096*4:
            raise ValueError('unexpected checkpoint tail')
    return p


def fixed(x):
    return np.rint(np.asarray(x)*D).astype(np.int64)


def sat(x):
    return np.clip(x,-2147483648,2147483647)


def mul(a,b):
    return sat((a*b+32768)//D)


def to_kv(x):
    return np.clip((x+128)//256,-32768,32767)


def rms(x,gamma):
    # Use unbounded integers for the sum of squares and integer square root.
    divisor = math.isqrt(sum(int(t)**2 for t in x)//64+42950)
    inv = ((1<<40)+divisor//2)//divisor
    return sat((mul(x,gamma)*inv+(1<<23))//(1<<24))


def weights(a,bits=8):
    step = np.maximum(np.max(np.abs(a),axis=1,keepdims=True),np.float32(1e-12))/np.float32((1<<(bits-1))-1)
    return np.rint(a/step).astype(np.int64), np.rint(step[:,0]*(1<<24)).astype(np.int64)


def attention(q,k,v):
    # Group contiguous runs with the same causal maximum. Only transitions
    # require rounding of the accumulated numerator and denominator.
    score = (k@q)*131//65536
    maxima = np.maximum.accumulate(score)
    cuts = np.r_[0,np.flatnonzero(np.diff(maxima))+1,len(score)]
    num = np.zeros(8,dtype=np.int64)
    den = 0
    for lo,hi in zip(cuts,cuts[1:]):
        if lo:
            alpha=EXP[min(3841,maxima[lo]-maxima[lo-1])]
            num=(num*alpha+16384)//32768
            den=(den*alpha+16384)//32768
        beta=EXP[np.minimum(3841,maxima[lo]-score[lo:hi])]
        num+=beta@v[lo:hi]
        den+=int(beta.sum())
    return np.clip((num+den//2)//den,-32768,32767)


class Fixed:
    def __init__(self,p,bits=8):
        self.emb=fixed(p['emb'])
        self.g={k:fixed(p[k]) for k in ('attnorm','ffnnorm','norm')}
        self.w={(l,k):weights(p[k][l]) for l in range(5)
                for k in ('q','k','v','o','gate','up','down')}
        self.w[5,'head']=weights(p['emb'],bits)
        self.kv=np.empty((5,2,512,4,8),dtype=np.int64)
        self.pos=0

    def project(self,l,k,x):
        w,scale=self.w[l,k]
        dot=w@x
        if int(np.max(np.abs(dot)))*int(scale.max())+(1<<23)>=2**63:
            raise OverflowError('projection product')
        return sat((dot*scale+(1<<23))//(1<<24))

    def rotate(self,x):
        angle=self.pos/np.power(10000.,np.arange(4)/4)
        c,s=fixed(np.cos(angle)),fixed(np.sin(angle))
        a,b=x.reshape(-1,4,2).transpose(2,0,1)
        return to_kv(sat((np.stack([a*c-b*s,a*s+b*c],axis=-1)+32768)//D)).reshape(-1,8)

    def step(self,token):
        x=self.emb[token]
        stages={(0,0):x}
        for l in range(5):
            y=stages[l,1]=rms(x,self.g['attnorm'][l])
            q,k,v=[self.project(l,name,y) for name in ('q','k','v')]
            stages[l,2],stages[l,3],stages[l,4]=q,k,v
            qr,kr,vr=self.rotate(q),self.rotate(k),to_kv(v).reshape(4,8)
            self.kv[l,:,self.pos]=np.stack([kr,vr])
            out=[]
            for h in range(4):
                keys,values=self.kv[l,:,:self.pos+1,h,:]
                out.extend(attention(query,keys,values) for query in qr[2*h:2*h+2])
            a=np.asarray(out).flatten()
            stages[l,'qrot'],stages[l,'key'],stages[l,'value']=qr.flatten(),kr.flatten(),vr.flatten()
            stages[l,'attention']=a
            stages[l,5]=self.project(l,'o',a*256)
            x=stages[l,6]=sat(x+stages[l,5])
            y=stages[l,7]=rms(x,self.g['ffnnorm'][l])
            gate=stages[l,8]=self.project(l,'gate',y)
            up=stages[l,9]=self.project(l,'up',y)
            grid=(gate+512)//1024
            sig=np.where(grid < -768,0,np.where(grid > 768,D,
                         fixed(1/(1+np.exp(-np.clip(grid,-768,768)/64.)))))
            hidden=stages[l,10]=mul(mul(gate,sig),up)
            stages[l,12]=self.project(l,'down',hidden)
            x=stages[l,11]=sat(x+stages[l,12])
        y=stages[5,13]=rms(x,self.g['norm'])
        self.pos+=1
        return stages,self.project(5,'head',y)


class Float:
    """FP32 teacher on the identical history, or a separate free-running generator."""
    def __init__(self,p):
        self.p={k:torch.from_numpy(v) for k,v in p.items()}
        self.kv=torch.empty(5,2,512,4,8)
        self.pos=0

    def step(self,token):
        p=self.p
        def norm(x,w):
            return x*torch.rsqrt(x.square().mean()+1e-5)*w
        angle=self.pos*10000.**(-torch.arange(0,8,2)/8)
        phase=torch.polar(torch.ones_like(angle),angle)
        def rotate(x):
            z=torch.view_as_complex(x.reshape(-1,4,2))
            return torch.view_as_real(z*phase).reshape(-1,8)
        x=p['emb'][token]
        stages={(0,0):x}
        for l in range(5):
            y=stages[l,1]=norm(x,p['attnorm'][l])
            q,k,v=[p[name][l]@y for name in ('q','k','v')]
            stages[l,2],stages[l,3],stages[l,4]=q,k,v
            qr,kr,vr=rotate(q),rotate(k),v.reshape(4,8)
            self.kv[l,:,self.pos]=torch.stack([kr,vr])
            keys,values=self.kv[l,:,:self.pos+1].repeat_interleave(2,dim=2)
            prob=torch.einsum('hd,thd->ht',qr,keys).div(math.sqrt(8)).softmax(-1)
            a=torch.einsum('ht,thd->hd',prob,values).flatten()
            stages[l,'qrot'],stages[l,'key'],stages[l,'value']=qr.flatten(),kr.flatten(),vr.flatten()
            stages[l,'attention']=a
            stages[l,5]=p['o'][l]@a
            x=stages[l,6]=x+stages[l,5]
            y=stages[l,7]=norm(x,p['ffnnorm'][l])
            g=stages[l,8]=p['gate'][l]@y
            u=stages[l,9]=p['up'][l]@y
            h=stages[l,10]=F.silu(g)*u
            stages[l,12]=p['down'][l]@h
            x=stages[l,11]=x+stages[l,12]
        y=stages[5,13]=norm(x,p['norm'])
        self.pos+=1
        return {k:v.numpy() for k,v in stages.items()},(p['emb']@y).numpy()
