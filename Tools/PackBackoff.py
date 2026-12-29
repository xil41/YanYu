"""Lossless read-only layout for the full-pinyin and abbreviated decoders.

Run from a checkout: python3 -IBS Tools/PackBackoff.py Resources .build/packed
Consumes the original Backoff.yyp. No network or separate model is needed.
"""
from pathlib import Path
import collections, hashlib, struct, sys
N = 0x5200
def pack(src, out):
    a=(src/'Backoff.yyp').read_bytes()
    if hashlib.sha256(a).hexdigest()!='6d58e12ef02e74a8fd28af8ef3d5af0377b732535904656e8fe65e9c0e232037':
        raise ValueError('Wrong source continuation table')
    idx=struct.unpack_from('<%dI'%(N+1),a,8)
    freq=a[12+4*N:12+5*N]
    data=memoryview(a)[12+5*N:]
    assert len(data)==idx[-1]*3
    # Rank by how many rows use a continuation. Stable tie break is code point.
    popular=collections.Counter(t for t,v in struct.iter_unpack('<HB',data))
    rank={t:i for i,t in enumerate(sorted(popular,key=lambda t:(-popular[t],t)))}
    assert len(rank)<8191
    common=sorted(range(N),key=lambda i:-freq[i])[:255]
    quick={k:i for i,k in enumerate(common,1)}
    early=bytearray(256*256)
    records=bytearray()
    lines=[]
    dense_total=tail_total=0
    for r in range(N):
        pairs=list(struct.iter_unpack('<HB',data[3*idx[r]:3*idx[r+1]]))
        if r in quick:
            known=dict(pairs)
            for k in common:
                v=int((known.get(k+0x4e00,20)*10-(freq[r]+freq[k])*4+214)/10)
                early[quick[r]*256+quick[k]]=int(v*35/100)&255
        # A dense block costs ten bytes plus one byte per present pair.
        # Keep the prefix yielding maximal savings over a three-byte list.
        by_rank=sorted((rank[k],v)for k,v in pairs)
        blocks=gain=0
        for i,(col,v)in enumerate(by_rank,1):
            length=(col>>6)+1
            if 2*i-10*length>gain:
                gain=2*i-10*length
                blocks=length
        tail=[q for q in pairs if rank[q[0]]>=64*blocks]
        pos=len(records)
        assert pos<1<<21 and len(tail)<128 and blocks<128
        lines.append(pos | len(tail)<<21 | blocks<<28 | rank.get(r+0x4e00,8191)<<35 |
                     freq[r]<<48 | quick.get(r,0)<<56)
        base=10*blocks+3*len(tail)
        i=0
        for j in range(blocks):
            mask=0
            first=i
            while i<len(by_rank) and by_rank[i][0]>>6==j:
                mask |= 1<<(by_rank[i][0]&63)
                i+=1
            records.extend(struct.pack('<QH',mask,base+first))
        for k,v in tail:records.extend(struct.pack('<HB',k,v))
        records.extend(v for k,v in by_rank[:i])
        assert len(records)-pos==3*len(pairs)-gain and len(tail)+i==len(pairs)
        dense_total+=i
        tail_total+=len(tail)
    # Two independent resources. The small 256x256 counts still have
    # precisely the original signed values. Its ordinal index is now shared.
    body=struct.pack('<%dQ'%N,*lines)+records
    new=struct.pack('<II',0x32504259,len(body)+8)+body
    assert len(records)<1<<21
    assert dense_total+tail_total==idx[-1]
    print('entries',idx[-1],'bitmapped',dense_total,'sparse',tail_total,'length',len(new))
    out.mkdir(parents=True,exist_ok=True)
    for file,blob in [('Backoff.yyp',new),('j256.bin',struct.pack('<I',256)+early)]:
        (out/file).write_bytes(blob)
        print(hashlib.sha256(blob).hexdigest(),file)
if __name__=='__main__':pack(Path(sys.argv[1]),Path(sys.argv[2]))
