"""Repack YYS2 to YYS4, reading source and writing target paths. Keep original node order."""
import struct,sys,hashlib
from pathlib import Path
def enc(fmt,*args):return struct.pack('<'+fmt,*args)
def unpack(d,f,p=0):return struct.unpack_from('<'+f,d,p)
def width(mask):return bin(mask&0x3ffffff).count("1")
def dense(ranks,maxrank):
    cut=maxrank
    while True:
        rem=sorted(set(r for r in ranks if r>=cut));new=maxrank-len(rem)
        if new==cut:break
        cut=new
    assert cut>=16
    return cut,rem,{v:cut+j for j,v in enumerate(rem)}
def pack(d):
    magic,s,n,e,m,big=unpack(d,'6I')
    assert magic==0x32535959 and len(d)==24+8*n+4*(e+32768-big)
    nodes=list(struct.iter_unpack('<II',d[24:24+8*n]))
    edges=unpack(d,'%dI'%e,24+8*n)
    overflow=unpack(d,'%dI'%(32768-big),24+8*n+4*e)
    ranks=[v>>17 if (v>>17)<big else overflow[(v>>17)-big] for v in edges]
    cut,rem,spill=dense(ranks,8192)
    # State offsets are in 32-bit words. Each mask (bit 31 terminal,
    # bit 26 fixed-width adjacency) immediately precedes its outgoing arcs.
    addr=[];total=0;pos=0
    for mask,index in nodes:
        k=width(mask)
        assert index==pos and not mask&0x7c000000
        pos+=k
        addr.append(total//4);total+=4*(1+k)
    assert total<1<<21 and pos==e
    header=enc('8I',0x34535959,s,n,total,m,cut,addr[-1],e)
    body=bytearray()
    for i,(mask,j) in enumerate(nodes):
        assert len(body)==4*addr[i]
        body+=enc('I',mask|(1<<26))
        for t in range(j,j+width(mask)):
            r=ranks[t];word=addr[edges[t]&131071] | (spill.get(r,r)<<19)
            body+=enc('I',word)
    return header+enc('%dI'%len(rem),*rem)+body+bytes(4)
def recover(d):
    magic,s,n,total,m,big,root,e=unpack(d,'8I')
    assert magic==0x34535959
    rem=unpack(d,'%dI'%(8192-big),32)
    data=d[32+4*len(rem):]
    p=0;nodes=[];edges=[];ranks=[];addr={}
    while p<total:
        addr[p//4]=len(nodes)
        h=unpack(data,'I',p)[0]
        k=width(h);assert h&(1<<26)
        nodes.append((h&0x83ffffff,len(edges)));p+=4
        for j in range(k):
            word=unpack(data,'I',p)[0]
            edges.append(addr[word&524287])
            code=word>>19
            ranks.append(code if code<big else rem[code-big])
            p+=4
    assert p==total and addr[root]==n-1 and len(edges)==e
    cut,spill,codes=dense(ranks,32768)
    orig=[v|(codes.get(r,r)<<17)for v,r in zip(edges,ranks)]
    return enc('6I',0x32535959,s,n,e,m,cut)+b''.join(enc('II',*x)for x in nodes)+enc('%dI'%e,*orig)+enc('%dI'%len(spill),*spill)
if __name__=='__main__':
    src,dest=map(Path,sys.argv[1:]); assert src.resolve()!=dest.resolve()
    data=src.read_bytes();image=pack(data)
    if recover(image)!=data:raise ValueError("Lossless graph check failed")
    dest.write_bytes(image)
    print(len(data),len(image),len(data)-len(image),unpack(image,'8I'),hashlib.sha256(image).hexdigest())
