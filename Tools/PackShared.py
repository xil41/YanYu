"""Compile the shared word inventory from pinned TSVs. Input is the original PackTables output, followed by a separate destination."""
from pathlib import Path
from collections import Counter
from itertools import groupby
from struct import pack,unpack_from
import hashlib
import sys
root=Path(sys.argv[1])
dest=Path(sys.argv[2])
dest.mkdir(exist_ok=True,parents=True)
resource=Path(sys.argv[3]) if len(sys.argv)>3 else Path(__file__).resolve().parents[1]/'Resources'
def u(b,w):return b.to_bytes(w,'little')
def read(a,i,n):return int.from_bytes(a[i:i+n],'little')
def group(a):
 row=[(k,tuple((w,int(t))for _,w,t in g))for k,g in groupby([line.split('\t')for line in (resource/(a+'.tsv')).read_text().splitlines()],key=lambda r:r[0])]
 return row
W,I=group('Words'),group('Initials')
def header(row):
 z=[0]*702
 for k,_ in row:
  x=k.replace("'","")
  z[27*(ord(x[0])-97)+(ord(x[1])-96 if len(x)>1 else 0)]+=1
 t=[0]
 for n in z:t.append(t[-1]+n)
 return pack('<703I',*t)
def offsets(starts):
 a,b,c=bytearray(),bytearray(),bytearray()
 for i in range(0,len(starts),16):
  v=starts[i:i+16];delta=[x-v[0]for x in v]
  if delta[-1]<256:
   a+=u(v[0],3);b+=bytes(delta)
  else:
   a+=u(0x800000|len(c),3);b+=bytes(len(v));c+=b''.join(u(x,3)for x in v)
 n=len(a)+len(b)
 array=a+b+c
 def off(i):
  x=read(array,(i>>4)*3,3)
  return read(array,n+(x&0x7fffff)+3*(i&15),3)if x&0x800000 else x+array[len(a)+i]
 assert all(off(i)==x for i,x in enumerate(starts))
 return array,off
def assemble(A,name):
 # Restore every byte of shipped YYP2 for comparison.
 body=bytearray();off=[];base=bytearray();rel=bytearray()
 for k,vals in A:
  sy=k.split("'");key=bytearray()
  for i,t in enumerate(sy):
   if i:key[-1]|=128
   key+=t.encode()
  off.append(len(body))
  body.append(len(key)|((key[0]&128)>>1)|(key[1]&128 if len(key)>1 else 0));body+=key[2:]
  for w,f in vals:
   n=(f<<3)|(len(w)-1)
   while n>=128:body.append((n&127)|128);n>>=7
   body.append(n);body+=w.encode('utf-16le')
 off.append(len(body))
 for i,x in enumerate(off):
  if i%256==0:o=x;base+=u(o,4)
  rel+=u(x-o,2)
 data=pack('<II',0x32505959,len(A))+header(A)+base+rel+body
 assert data==(root/(name+'.yyp')).read_bytes()
 print(name,'roundtrip SHA256',hashlib.sha256(data).hexdigest())
vocab=Counter((c,s)for k,v in W for w,f in v for c,s in zip(w,k.split("'")))
ids={k:i for i,(k,n)in enumerate(vocab.most_common())};sy=sorted({s for c,s in ids})
assert len(ids)<=16384 and len(sy)<=512
# A character can have several readings. Keep a distinct symbol per reading.
# Each symbol keeps an explicit reading. Only spelling comparisons need
# the separate string pool. Hanzi retrieval stays a single aligned read.
syid={s:i for i,s in enumerate(sy)}
assert len(sy)<=512 and all(1<=len(s)<=6 for s in sy)
T=b''.join(pack('<HH',ord(c),len(s)|(syid[s]<<3))for c,s in ids)
T+=b''.join(pack('<I',sum((ord(v)-96)<<(j*5)for j,v in enumerate(s)))for s in sy)
def symbol(i):
 c,h=unpack_from('<HH',T,i*4)
 q=read(T,4*(len(ids)+(h>>3)),4)
 return chr(c),''.join(chr(96+((q>>(j*5))&31))for j in range(h&7))
symbols=[symbol(i)for i in range(len(ids))]
assert symbols==list(ids)
# Codebook. A default layout always fits. Assign spare byte codes
# to the most frequent smaller layouts carrying the weight's high bits.
def layout(k,word,f):
 zz=[ids[e]for e in zip(word,k.split("'"))]
 n=len(zz)
 assert n==len(word)==len(k.split("'")) and f>0
 b=max(8,max(zz).bit_length())
 nbytes=1+(n*b+(f-1).bit_length()+7)//8
 extra=(nbytes-2)*8-n*b
 special=None if extra<0 else (n,b,nbytes-1,(f-1)>>extra)
 return zz,(n,b,nbytes,0),special
base=Counter();short=Counter()
for k,vals in W:
 for word,f in vals:
  zz,d,s=layout(k,word,f);base[d]+=1
  if s is not None:short[s]+=1
formats=list(base)+[d for d,_ in short.most_common(256-len(base))]
book={d:i for i,d in enumerate(formats)}
assert len(book)==len(formats)==256
entries=bytearray()
for n,b,size,hi in formats:
 used=(size-1)*8-b*n
 assert 0<=used<=31 and used+(n*b&7)<=32 and 1<=n<=8
 entries+=pack('<BBBBI',n,b,size,used,(hi<<used)+1)
T=bytes(entries)+T
Wdata=bytearray();starts=[];ptr={}
for k,vals in W:
 starts.append(len(Wdata))
 for word,f in vals:
  ptr[(word,f)]=len(Wdata)
  zz,d,s=layout(k,word,f)
  code=book.get(s,book[d])
  n,b,size,used,bias=unpack_from('<BBBBI',entries,8*code)
  v=f-bias
  assert 0<=v<1<<used
  for j in reversed(zz):v=v<<b|j
  Wdata.append(code)
  Wdata+=u(v,size-1)
Woff,woff=offsets(starts+[len(Wdata)])
def decode(p):
 n,b,nb,used,bias=unpack_from('<BBBBI',T,8*Wdata[p])
 a=read(Wdata,p+1,nb-1)
 pairs=[symbols[(a>>(i*b))&((1<<b)-1)]for i in range(n)]
 return p+nb,"'".join(s for c,s in pairs),(''.join(c for c,s in pairs),bias+(a>>(n*b)))
wout=[]
for i in range(len(W)):
 p=woff(i);limit=woff(i+1);uu=[];k=None
 while p<limit:
  p,syll,sel=decode(p)
  assert k==None or k==syll
  k=syll;uu.append(sel)
 assert p==limit
 wout.append((k,tuple(uu)))
assert wout==W
assemble(wout,'Words')
assert len(Wdata)<1<<20
# Initials are recovered exactly from the ordered pronunciation of first candidate.
ipos=[];Irefs=bytearray()
for k,vals in I:
 ipos.append(len(Irefs)//3)
 for wf in vals:Irefs+=u(ptr[wf],3)
Ioff,ioff=offsets(ipos+[len(Irefs)//3])
iout=[]
for i in range(len(I)):
 uu=[];k=None
 for j in range(ioff(i),ioff(i+1)):
  p,syll,sel=decode(read(Irefs,j*3,3));x=''.join(s[0] for s in syll.split("'"))
  assert k==None or k==x
  k=x;uu.append(sel)
 iout.append((k,tuple(uu)))
assert iout==I
assemble(iout,'Initials')
def pack20(refs):
 out=bytearray()
 for i in range(0,len(refs),6):
  a=read(refs,i,3);b=read(refs,i+3,3)
  out+=u(a|(b<<20),5)
 return out

def signature(rows,skip):
 def code(k):
  s=k.replace("'","")[skip:]
  return 2*sum((ord(c)-96)<<(10-j*5) for j,c in enumerate(s[:3]))+int(len(s)>3)
 return b''.join(u(code(k),2)for k,_ in rows)
def store(name,tag,rows,offsets,chars,data):
 # Prefix bounds, 16-bit lookahead and relative offsets are all row-indexed.
 # Only Initials uses references, in units of 20-bit integers.
 src=header(rows)
 sig=signature(rows,3 if name=='Words' else 2)
 payload=bytearray(64)
 addrs=[]
 for item in (src,sig,offsets,chars,data):
  while len(payload)%8:payload.append(0)
  addrs.append(len(payload));payload.extend(item)
 size=len(payload);payload+=bytes(16)
 payload[:40]=pack('<10I',tag,len(rows),*addrs,size,len(ids) if chars else 0,len(payload))
 (dest/(name+'.yyp')).write_bytes(payload)
 print(name,'bytes',len(payload),'locations',addrs)
store('Words',0x35575959,W,Woff,T,Wdata)
store('Initials',0x35495959,I,Ioff,b'',pack20(Irefs))
