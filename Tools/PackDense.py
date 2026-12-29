"""Pack full-resolution lattice entries and verify the inverse."""
import struct,hashlib,collections,sys,subprocess,tempfile
from pathlib import Path as P
def loadr(source):
 data=(source/'Lattice.yyp').read_bytes()
 assert hashlib.sha256(data).hexdigest()=='d7f6e9ace989ad00b861be1d8e260e63cfb08d8dbd5338c5b32fbea3bd9a6ab4'
 _,m,extra,n=struct.unpack_from('<4I',data)
 desc=struct.unpack_from('<1536Q',data,16)
 ptr=struct.unpack_from('<%dI'%((m>>5)+1),data,16+1536*8)
 p=16+1536*8+4*len(ptr);b=p+m+1
 def off(i):return ptr[i>>5]+data[p+i]+(i&31)*8-256
 rows=[]
 for i in range(m):
  start=b+off(i);end=b+off(i+1);r=[]
  while start<end:
   tag=data[start];start+=1
   if tag>=250:tag=(tag-250)*256+data[start];start+=1
   d=desc[tag];n=1+((d>>8)&3)
   w=struct.unpack_from('<%dH'%n,data,start);start+=2*n
   r.append((tag,d,w))
  assert start==end
  rows.append(r)
 return data,rows,desc
def coef(source):
 b=(source/'Backoff.yyp').read_bytes()
 n=0x5200
 idx=struct.unpack_from('<%dI'%(n+1),b,8)
 f=b[12+4*n:12+5*n];table=memoryview(b)[12+5*n:]
 def trunc(q,k):return q//k if q>=0 else -((-q)//k)
 maps=[dict(struct.iter_unpack('<HB',table[3*i:3*j])) for i,j in zip(idx,idx[1:])]
 def score(w):
  return sum(trunc(34*trunc(10*maps[a-0x4e00].get(b,20)-4*(f[a-0x4e00]+f[b-0x4e00])+214,10),100)for a,b in zip(w,w[1:]))
 return score
def compact(reference,source,dest):
 raw,rows,desc=loadr(reference)
 sc=coef(source)
 freq=collections.Counter(c for r in rows for _,_,w in r for c in w)
 symbols=[c for c,_ in freq.most_common()]
 ids={c:i for i,c in enumerate(symbols)}
 assert len(ids)<=8192
 shortcuts=collections.Counter();pack=[]
 for row in rows:
  pack.append([])
  for k,d,w in row:
   n=len(w);c=[ids[t]for t in w];m=max(c)
   bits=13 if m>4095 else 10 if n>=3 and m<1024 else 12
   if n==1:bits=13
   code=sum(t<<(bits*i)for i,t in enumerate(c))
   width=(n*bits+7)//8
   bonus=sc(w)
   mode=int(n>=2 and (d&127)>=65)
   if mode==1:
    assert -128<=bonus<=127
    code|=(bonus&255)<<(8*width);width+=1
   assert d<1<<56 and width<=8
   key=(k,bits,width,mode)
   pack[-1].append((key,code))
   shortcuts[key]+=1
 keys=list(k for k,_ in shortcuts.most_common())
 assert len(keys)<2048
 words=[];table=bytearray()
 tag={k:j for j,k in enumerate(keys)}
 for k,b,w,mode in keys:
  metadata=desc[k]|(b<<56)|(w<<60)
  words.append(metadata)
  table+=struct.pack('<Q',metadata)
 table+=bytes(8*(2048-len(words)))
 body=bytearray();bounds=[]
 for row in pack:
  bounds.append(len(body))
  for k,v in row:
   j=tag[k];l=k[2]
   if j<248:body.append(j)
   else:body.extend((248+(j>>8),j&255))
   body+=v.to_bytes(l,'little')
 bounds.append(len(body))
 m=len(rows)
 dskip=7
 directory=bytearray();relative=bytearray()
 for i in range(0,len(bounds),64):
  t=[v-dskip*j for j,v in enumerate(bounds[i:i+64])]
  assert max(t)-min(t)<256
  directory+=struct.pack('<I',min(t)+512)
  relative.extend(v-min(t)for v in t)
 head=struct.pack('<4I',0x354c5959,m,dskip,len(body))
 blob=head+table+struct.pack('<8192H',*(symbols+[0]*(8192-len(symbols))))+directory+relative+body+bytes(8)
 dest.mkdir(exist_ok=True)
 (dest/'Lattice.yyp').write_bytes(blob)
 print('tags',len(keys),'bytes',len(blob),'saved',len(raw)-len(blob),'max width',max(k[2]for k in keys))
 # Separate load and restoration of every entry and its score. Rebuild the old
 # descriptor order by the original first-seen tie break, without an index dump.
 z=(dest/'Lattice.yyp').read_bytes()
 t=struct.unpack_from('<2048Q',z,16);sy=struct.unpack_from('<8192H',z,16400)
 start=32784;slots=1+(m>>6)
 rel=start+4*slots;data=rel+m+1
 def loc(i):return data+struct.unpack_from('<I',z,start+4*(i>>6))[0]+dskip*(i&63)+z[rel+i]-512
 back=bytearray();offsets=[];count=collections.Counter()
 for i,r in enumerate(rows):
  p=loc(i);stop=loc(i+1);offsets.append(len(back))
  for k,d,w in r:
   head=z[p];p+=1
   if head>=248:head=(head-248)*256+z[p];p+=1
   meta=t[head];bits=meta>>56&15;width=meta>>60;n=1+((meta>>8)&3)
   v=int.from_bytes(z[p:p+width],'little');p+=width
   ch=tuple(sy[(v>>(j*bits))&((1<<bits)-1)] for j in range(n))
   assert ch==w and meta&((1<<56)-1)==d
   mode=keys[head][3]
   if mode==1: assert sc(ch)==int.from_bytes(z[p-1:p],'little',signed=True)
   count[d]+=1
   if k<250:back.append(k)
   else:back.extend((250+(k>>8),k&255))
   back+=struct.pack('<%dH'%n,*ch)
  assert p==stop
 offsets.append(len(back))
 assert [k for k,_ in count.most_common()]==list(desc[:len(count)])
 ptr=bytearray();delta=bytearray()
 for i in range(0,len(offsets),32):
  block=[v-j*8 for j,v in enumerate(offsets[i:i+32])]
  ptr+=struct.pack('<I',min(block)+256)
  delta.extend(v-min(block)for v in block)
 restored=struct.pack('<4I',0x344c5959,m,0,len(back))+struct.pack('<1536Q',*desc)+ptr+delta+back+bytes(8)
 assert restored==raw
 print('roundtrip',hashlib.sha256(restored).hexdigest(),flush=True)

if __name__=='__main__':
 if not __debug__:raise RuntimeError('Assertions required')
 # First generate build 28's lattice from the lossless packed reference.
 # Then derive the read-only ranks and optional score byte. Precompute only
 # contributions that depend on the term itself. Integer division is toward zero.
 ref,out=map(P,sys.argv[1:])
 tool=P(__file__).resolve().parent
 source=tool.parent/'Resources'
 out.mkdir(parents=True,exist_ok=True)
 with tempfile.TemporaryDirectory(dir=out)as directory:
  stage=P(directory)
  subprocess.run([sys.executable,'-IBS',tool/'PackSentence.py',ref,stage],check=True)
  compact(stage,source,out)
  g=bytearray((stage/'Spelling.yyp').read_bytes())
  g[4:8]=struct.pack('<I',(out/'Lattice.yyp').stat().st_size)
  (stage/'Spelling.yyp').write_bytes(g)
  subprocess.run([sys.executable,'-IBS',tool/'PackGraph.py',stage/'Spelling.yyp',out/'Spelling.yyp'],check=True)
