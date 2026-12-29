#!/usr/bin/env python3
"""Generate a bounded word-pair table from a pinned WowType words.lm.
Data output only: CC BY-SA 4.0. See NOTICE.md. Requires Python 3 + NumPy.
The build reads no test cases, user text, history, or network resources.
"""
import argparse
from pathlib import Path
import hashlib
import struct
import numpy as np

EXPECTED_WT='42cb7c4a7cededa29b1a9ff105530085529fefff96535cc051341ebd51605dbe'

def source(model):
    raw=model.read_bytes()
    if hashlib.sha256(raw).hexdigest()!=EXPECTED_WT:
        raise ValueError('expected WowType words.lm 2026.11.09')
    magic,version,n,m=struct.unpack_from('<4sIII',raw)
    assert (magic,version,n,m)==(b'WTLM',1,346126,4000000)
    p=16; terms=[]
    for _ in range(n):
        z=raw[p]
        terms.append(raw[p+1:p+z+1].decode('utf-8'))
        p+=1+z
    back=np.frombuffer(raw,'<f4',n,p).astype('f8');p+=n*4
    off=np.frombuffer(raw,'<u4',n+1,p);p+=(n+1)*4
    right=np.frombuffer(raw,'<u4',m,p);p+=m*4
    sc=np.frombuffer(raw,'<f4',m,p);p+=m*4
    assert p==len(raw) and off[0]==0 and off[-1]==m and np.isfinite(sc).all()
    assert (off[1:]>=off[:-1]).all() and right.max()<n and np.isfinite(back).all()
    left=np.repeat(np.arange(n,dtype='u4'),np.diff(off).astype('i8'))
    return terms,left,right,back,sc

def readings(lex):
    # Reconstruct only the unique terms available to the adaptive decoder.
    raw=lex.read_bytes()
    ns,nr=struct.unpack_from('<II',raw)
    assert 0<ns<512 and 0<nr<=8192
    p=8+ns*8
    chars=np.frombuffer(raw,'<u2',2*nr,p)[::2];p+=nr*4
    base=np.frombuffer(raw,'<u4',100,p);p+=400
    off=np.frombuffer(raw,'<u2',25399,p).astype('u4')+base[np.arange(25399)//256];p+=25399*2
    data=np.frombuffer(raw,'<u2',offset=p)
    assert off[0]==0 and off[-1]==len(data) and (off[1:]>=off[:-1]).all()
    vocab={}
    for i in range(25398):
        start,end=int(off[i]),int(off[i+1])
        length=1 if i<23 or i>=24886 else 2 if i<552 else 3 if i<12719 else 4
        stride=max(length,2)
        assert (end-start)%stride==0
        for j in range(start,end,stride):
            a=data[j:j+stride]
            word=''.join(chr(chars[x&8191]) for x in a[int(length==1):])
            cost=int(a[0]) if length==1 else 2*sum((int(x)>>13)<<(3*k)for k,x in enumerate(a))
            vocab[word]=min(cost,vocab.get(word,65535))
    return vocab

def mix(a,b,seed,count):
    v=(a*np.uint64(0x9e3779b97f4a7c15)) ^ (b*np.uint64(0xbea225f9eb34556d)) ^ np.uint64(seed)
    v=(v^(v>>29))*np.uint64(0x94d049bb133111eb)
    bucket=(((v>>32)*np.uint64(count))>>32).astype('u4')
    tag=v.astype('u4')<<7
    return bucket,tag

def generate(model,lex,buckets,out,measures=False,profile="balanced"):
    if not 64<=buckets<=1048576:raise ValueError('invalid bucket count')
    if out.resolve() in [model.resolve(),lex.resolve()]:raise ValueError('output cannot overwrite source')
    vocab=readings(lex)
    words,left,right,floor,sc=source(model)
    n=len(words)
    degree=(np.bincount(left,minlength=n)+np.bincount(right,minlength=n))
    costs=np.asarray([vocab.get(w,65535) for w in words],dtype='u2')
    code=np.asarray([int.from_bytes(w.encode('utf-16-be'),'big')if w in vocab else 0 for w in words],dtype='u8')
    lengths=np.asarray([len(w)for w in words],dtype='u1')
    mask=(costs[left]!=65535)&(costs[right]!=65535)
    left=left[mask];right=right[mask];s=sc[mask].astype('f8')
    # Positive excess co-occurrence over independent unigrams. Use a small
    # fraction of the backoff separated by the source model for common terms.
    one=(lengths[left]==1)&(lengths[right]==1)
    gain=s-0.32*np.maximum(floor[left],-2.5)
    usable=(gain>=np.where(one,0.9,0.48))&(left!=right)
    # Bounded type degree stops universal particles monopolising the table.
    # Favour frequent words from the installed dictionary over rare high-PMI
    # collocations. The 1+1 case already has character-level evidence.
    freq=np.log1p(np.minimum(degree,2600))-np.minimum(175,costs)*0.012
    rank=freq[left]+freq[right]+1.65*np.minimum(gain,4.75)-np.where(one,1.75,0.)
    if profile=='everyday':
        # Preserve high-degree vocabulary for predication and conversation.
        common=np.log1p(np.minimum(degree,8500))-np.minimum(175,costs)*0.007
        rank=common[left]+common[right]+0.76*np.minimum(gain,4.75)-np.where(one,1.10,0.)
    if profile=='connect':
        # The cross-term evidence is often weak for individually frequent
        # words. Retain frequent compatible pairs without stacking rare PMI.
        common=np.log1p(np.minimum(degree,5600))-np.minimum(175,costs)*0.004
        rank=common[left]+common[right]+0.62*np.minimum(gain,4.0)-np.where(one,0.50,0.)
    priority=np.rint(rank*16384).astype('i4')
    reward=np.rint(np.minimum(gain,5.5)*np.where(one,10.,16.)).clip(0,88).astype('u4')
    if profile=='connect':
        support=(np.minimum(degree[left],degree[right]).astype('f8')+4)
        reward=np.rint((np.minimum(gain,4.5)*11+16)*np.where(one,0.72,1.)*np.clip(np.log(support)/5.2,0.6,1.0)).clip(0,88).astype('u4')
    k=np.flatnonzero(usable)
    k=k[np.argsort(-priority[k],kind='stable')]
    seed=1
    while seed<=16:
        b,t=mix(code[left],code[right],seed,buckets)
        v=k[np.argsort(b[k],kind='stable')]
        picked=np.r_[v[:4],v[4:][b[v[4:]]!=b[v[:-4]]]]
        rows=b[picked]
        occupancy=np.bincount(rows,minlength=buckets)
        rankInBucket=np.arange(len(rows))-np.repeat(np.cumsum(occupancy)-occupancy,occupancy)
        assert np.max(rankInBucket)<4
        tab=np.zeros((buckets,4),dtype='<u4')
        tab[rows,rankInBucket]=t[picked]|reward[picked]
        # Check all input bigrams including dropped ones against exact membership.
        expected=np.zeros(len(left),dtype='u4');expected[picked]=reward[picked]
        result=np.zeros_like(expected)
        for col in range(4):
            slot=tab[b,col]
            result|=np.where((slot^t)<128,slot&127,np.uint32(0))
        if np.array_equal(result,expected):break
        seed+=1
    else:raise RuntimeError('tag collision; change bucket count')
    raw=struct.pack('<4I',0x314c5759,buckets,seed,len(picked))+tab.tobytes()
    out.write_bytes(raw)
    print(out,len(raw),'bytes',len(picked),'kept of',len(left),'eligible',int(usable.sum()),'seed',seed,hashlib.sha256(raw).hexdigest(),flush=True)
    if measures:
        types=lengths[left]*5+lengths[right]
        print('  length, full, eligible, kept')
        for i in range(1,5):
            for j in range(1,5):
                x=types==5*i+j
                print(' ',i,j,int(x.sum()),int(np.sum(usable&x)),int(np.sum((expected>0)&x)))
        print('  kept endpoints',len(np.unique(np.r_[left[picked],right[picked]])))
        print('  score quantiles',np.percentile(expected[picked],[0,25,50,75,100]))
        pos=(expected>0)
        for count in [200,500,1000,2000,4000,8000]:
            active=(costs<65535)
            top=np.flatnonzero(active)[np.argsort(-degree[active],kind='stable')[:count]]
            both=np.zeros(n,dtype=bool);both[top]=True
            f=both[left]&both[right]&usable
            print('  high-degree',count,int(np.sum(pos&f)),int(np.sum(f)),float(np.mean(pos[f])))

if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('model',type=Path)
    p.add_argument('--lex',type=Path,default=Path('Resources/Adaptive/c.bin'))
    p.add_argument('--out',type=Path,default=Path('links.bin'))
    p.add_argument('--buckets',type=int,default=65536)
    p.add_argument('--stats',action='store_true')
    p.add_argument('--profile',choices=['balanced','everyday','connect'],default='balanced')
    a=p.parse_args();generate(a.model,a.lex,a.buckets,a.out,a.stats,a.profile)
