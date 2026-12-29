"""Offline inverse of the changed data formats. The old files are opened only after reconstruction."""
from pathlib import Path as P
from struct import pack,unpack_from
import sys,collections,hashlib,runpy
def get(data,p,n):return int.from_bytes(data[p:p+n],'little')
def put(i,n):return i.to_bytes(n,'little')
def arrays(code,items):return pack('<%d%s'%(len(items),code),*items)
def off_table(loc):
 anchors,small,spill=bytearray(),bytearray(),bytearray()
 for p in range(0,len(loc),16):
  v=loc[p:p+16]
  if v[-1]-v[0]<256:
   anchors+=put(v[0],3)
   small+=bytes(t-v[0] for t in v)
  else:
   anchors+=put(len(spill)|0x800000,3)
   small+=bytes(len(v))
   spill+=b''.join(put(t,3) for t in v)
 return anchors+small+spill
def restore_words(w,i):
 old={}
 refs={}
 for f,data in [('Words',w),('Initials',i)]:
  magic,n,bound,sig,off,sym,body,end,nchars,total=unpack_from('<10I',data)
  assert total==len(data)
  def offset(row):
   t=get(data,off+(row>>4)*3,3)
   p=off+3*((n+16)//16)
   return get(data,p+n+1+(t&0x7fffff)+3*(row&15),3) if t>>23 else t+data[p+row]
  blob=bytearray(64)
  locations=[]
  for addr,sz in [(bound,703*4),(sig,n*2)]:
   blob+=bytes((-len(blob))&7);locations.append(len(blob));blob+=data[addr:addr+sz]
  if f=='Words':
   assert magic==0x35575959
   letters=bytearray()
   for j in range(nchars):
    u,t=unpack_from('<HH',data,sym+2048+4*j)
    letters+=pack('<HHI',u,t&7,get(data,sym+2048+4*(nchars+(t>>3)),4))
   out=bytearray();pos=[]
   for row in range(n):
    p=offset(row);e=offset(row+1);pos.append(len(out))
    while p<e:
     p0=p
     k,b,size,bits,hi=unpack_from('<BBBBI',data,sym+8*data[body+p])
     v=get(data,body+p+1,size-1)
     ids=[(v>>(b*j))&((1<<b)-1) for j in range(k)]
     val=hi+(v>>(k*b))
     bw=11 if max(ids)<2048 else 14
     for j in reversed(ids):val=(val<<bw)+j
     span=(val.bit_length()+7)//8
     refs[p0]=len(out)
     out.append((k-1)|((bw==14)<<3)|((span-2)<<4))
     out+=put(val,span);p+=size
    assert p==e
   pos.append(len(out))
   assert len(refs)==150322
  else:
   assert magic==0x35495959
   letters=b''
   pos=[offset(k)for k in range(n+1)]
   assert pos[-1]==74393
   out=bytearray()
   for p in range(0,pos[-1],2):
    v=get(data,body+(p//2)*5,5)
    out+=put(refs[v&1048575]+((refs[v>>20] if p+1<pos[-1] else 0)<<20),5)
  for item in (off_table(pos),letters,out):
   blob+=bytes((-len(blob))&7);locations.append(len(blob));blob+=item
  length=len(blob);blob+=bytes(16)
  blob[:40]=pack('<10I',magic-0x1000000,n,*locations,length,nchars,len(blob))
  old[f]=bytes(blob)
 return old
def restore_lattice(z):
 tag,m,stride,n=unpack_from('<4I',z)
 assert tag==0x354c5959
 meta=unpack_from('<2048Q',z,16)
 chars=unpack_from('<8192H',z,16400)
 ptr=unpack_from('<%dI'%((m>>6)+1),z,32784)
 r=32784+4*len(ptr);start=r+m+1
 def off(i):return start+ptr[i>>6]+z[r+i]+stride*(i&63)-512
 assert off(0)==start and off(m)==len(z)-8==start+n
 hist=collections.Counter();payloads=[]
 for i in range(m):
  p,e=off(i),off(i+1);row=[]
  while p<e:
   code=z[p];p+=1
   if code>=248:code=((code-248)<<8)+z[p];p+=1
   v=meta[code];b=(v>>56)&15;size=v>>60
   d=v&((1<<56)-1)
   assert size>0 and b in (10,12,13)
   count=1+((d>>8)&3)
   data=get(z,p,size);p+=size;hist[d]+=1
   row.append((d,arrays('H',[chars[(data>>(b*k))&((1<<b)-1)]for k in range(count)])))
  assert p==e
  payloads.append(row)
 tab=[q for q,x in hist.most_common()];assert len(tab)==1481
 ranks={v:i for i,v in enumerate(tab)}
 body=bytearray();idx=[]
 for row in payloads:
  idx.append(len(body))
  for q,w in row:
   i=ranks[q]
   body+=bytes([i])if i<250 else bytes([250+(i>>8),i&255])
   body+=w
 idx.append(len(body));ptr=[];rel=bytearray()
 for i in range(0,len(idx),32):
  pos=[v-j*8 for j,v in enumerate(idx[i:i+32])]
  ptr.append(min(pos)+256)
  rel.extend(t-min(pos)for t in pos)
 return pack('<4I',0x344c5959,m,0,len(body))+arrays('Q',tab+[0]*(1536-len(tab)))+arrays('I',ptr)+rel+body+bytes(8)
def restore_pairs(b):
 magic,span,seed,keys,count=unpack_from('<5I',b)
 assert magic==0x36524759
 n=(span+63)//64;p=20+8*n
 x=bytearray(pack('<5I',0x33524759,span,seed,keys,count))
 for j in range(n):
  x+=put(get(b,p+2*j,2)+j*(j+118478)//4096,4)+b[20+8*j:28+8*j]
 return x+b[20+10*n:]
if __name__=='__main__':
 if not __debug__:raise RuntimeError('Assertions required')
 src,reference=map(P,sys.argv[1:])
 def rd(k):return (src/(k+'.yyp')).read_bytes()
 archive=restore_words(rd('Words'),rd('Initials'))
 archive['Lattice']=restore_lattice(rd('Lattice'))
 archive['Pairing']=restore_pairs(rd('Pairing'))
 graph=bytearray(runpy.run_path(str(P(__file__).with_name('PackGraph.py')))['recover'](rd('Spelling')))
 graph[4:8]=put(len(archive['Lattice']),4)
 archive['Spelling']=graph
 for k,data in sorted(archive.items()):
  assert data==(reference/(k+'.yyp')).read_bytes(),k
  print(k,len(data),len(rd(k)),len(data)-len(rd(k)),hashlib.sha256(data).hexdigest())
 print('ALL 5 MATCH ORIGINAL BYTES')
