#!/usr/bin/env python3
"""Build the 4-bit whole-term degree prior. Offline, no evaluation or personal data.
Usage: python3 -IBS Tools/BuildJPWeights.py words.lm Resources/Adaptive/jp.bin
The adapted weights are CC BY-SA 4.0. See Resources/WowType-NOTICE.txt.
"""
from pathlib import Path
import hashlib,struct,sys

def build(source,vocab):
    if hashlib.sha256(source).hexdigest()!='42cb7c4a7cededa29b1a9ff105530085529fefff96535cc051341ebd51605dbe':
        raise ValueError('Unexpected WowType words.lm')
    if hashlib.sha256(vocab).hexdigest()!='db8326c6c96e9b0e9b42af4577125f00ff5c89584a46b4d0393c147a83fb8ad8':
        raise ValueError('Initials postings differ from the supported c.bin')
    n,m=struct.unpack_from('<II',source,8)
    p=16; words=[]
    for _ in range(n):
        length=source[p]; words.append(source[p+1:p+1+length].decode()); p+=1+length
    p+=4*n
    start=struct.unpack_from('<%dI'%(n+1),source,p)
    p+=4*(n+1)
    degree=[b-a for a,b in zip(start,start[1:])]
    for (i,) in struct.iter_unpack('<I',memoryview(source)[p:p+4*m]):
        degree[i]+=1
    # Rounded binary log of one plus the number of distinct incoming and
    # outgoing neighbours. Use integer arithmetic to stay reproducible.
    weights={w:min(15,((d+1)**2).bit_length()//2) for w,d in zip(words,degree)}
    ns,nr=struct.unpack_from('<II',vocab)
    p=8+ns*8
    chars=[chr(c) for c,sy in struct.iter_unpack('<HH',vocab[p:p+4*nr])]
    p+=4*nr
    pages=struct.unpack_from('<100I',vocab,p); p+=400
    off=[v+pages[i//256] for i,v in enumerate(struct.unpack_from('<25399H',vocab,p))]; p+=2*25399
    rows=struct.unpack_from('<%dH'%off[-1],vocab,p)
    assert [off[i] for i in (23,552,12719,24886)]==[1074,43276,99103,223171]
    out=bytearray()
    for first,end,width in [(23,552,2),(552,12719,3)]:
        for j in range(off[first],off[end],width):
            text=''.join(chars[v&8191] for v in rows[j:j+width])
            out.append(weights.get(text,0))
    assert len(out)==39710
    return bytes(a|(b<<4) for a,b in zip(out[::2],out[1::2]))

if __name__=='__main__':
    model,dest=map(Path,sys.argv[1:])
    lex=Path(__file__).resolve().parents[1]/'Resources'/'Adaptive'/'c.bin'
    if dest.resolve() in (lex.resolve(),model.resolve()):raise ValueError('Refuse to overwrite input')
    dest.write_bytes(build(model.read_bytes(),lex.read_bytes()))
