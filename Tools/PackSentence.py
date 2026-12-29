from pathlib import Path as P
import sys,collections,struct,hashlib
def write(p,data):
 temp=p.with_suffix('.pending');temp.write_bytes(data);temp.replace(p)
s=P(sys.argv[1])
d=P(sys.argv[2])
L=(s/'Lattice.yyp').read_bytes()
M=struct.unpack_from('<I',L,4)[0]
k=(M>>8)+1
ofs=struct.unpack_from('<%dI'%k,L,8)
rel=struct.unpack_from('<%dH'%(M+1),L,8+4*k)
start=8+4*k+2*(M+1)
a=[ofs[i>>8]+rel[i]+start for i in range(M+1)]
assert a[-1]==len(L)
rows=[]; counter=collections.Counter()
for lo,hi in zip(a,a[1:]):
 seg=[]
 while lo<hi:
  v,w,f=L[lo:lo+3]
  n=1+(w&3); z=3+4*(v>>7)
  descriptor=int.from_bytes(L[lo:lo+z],'little')
  counter[descriptor]+=1
  seg.append((descriptor,L[lo+z:lo+z+2*n]))
  lo+=z+2*n
 assert lo==hi
 rows.append(seg)
keys=[key for key,_ in counter.most_common()]
assert len(keys)<1536
ids={v:i for i,v in enumerate(keys)}
packed=bytearray(); offsets=[]
for row in rows:
 offsets.append(len(packed))
 for desc,word in row:
  code=ids[desc]
  if code<250:packed.append(code)
  else:packed.extend((250+(code>>8),code&255))
  packed.extend(word)
offsets.append(len(packed))
for group in [8,16,32,64]:
 peaks=[]
 for i in range(0,M+1,group):
  pos=[v-j*8 for j,v in enumerate(offsets[i:i+group])]
  peaks.append(max(pos)-min(pos))
 print(group,max(peaks),sum(x>255 for x in peaks))
# Short relative offsets, plus exceptional buckets with full 16-bit offsets.
group=32
ptr=[];rel=[];extra=[]
for i in range(0,M+1,group):
 pos=[v-j*8 for j,v in enumerate(offsets[i:i+group])]
 if max(pos)-min(pos)<=255:
  base=min(pos)
  ptr.append(base+256)
  rel.extend(v-base for v in pos)
 else:
  ptr.append(0x80000000+len(extra))
  rel.extend([0]*len(pos));extra.extend(offsets[i:i+len(pos)])
assert min(ptr)>=0 and not extra, 'Wide relative offsets require a different layout'
pack=lambda k,v:struct.pack('<%d%s'%(len(v),k),*v)
body=pack('Q',keys+[0]*(1536-len(keys)))+pack('I',ptr)+pack('I',extra)+bytes(rel)
new=struct.pack('<4I',0x344c5959,M,len(extra),len(packed))+body+packed+bytes(8)
write(d/'Lattice.yyp',new)
sp=bytearray((s/'Spelling.yyp').read_bytes())
sp[4:8]=struct.pack('<I',len(new))
write(d/'Spelling.yyp',sp)
print('metadata',len(keys),'rows',sum(counter.values()),'extras',len(extra),'bytes',len(new),'savings',len(L)-len(new),flush=True)
# Reconstruct the original file with all original offsets and byte contents.
new=(d/'Lattice.yyp').read_bytes()
magic,m,ne,nb=struct.unpack_from('<4I',new)
codes=struct.unpack_from('<1536Q',new,16)
g=(m>>5)+1
ptr=struct.unpack_from('<%dI'%g,new,16+8*1536)
wide=struct.unpack_from('<%dI'%ne,new,16+8*1536+4*g)
r=16+8*1536+4*(g+ne)
def off(i):
 v=ptr[i>>5]
 return wide[(v&0x7fffffff)+(i&31)] if v>>31 else v+new[r+i]+(i&31)*8-256
p=r+m+1
result=bytearray();bounds=[]
for i in range(m):
 lo=p+off(i); hi=p+off(i+1)
 bounds.append(len(result))
 while lo<hi:
  tag=new[lo];lo+=1
  if tag>=250: tag=(tag-250)*256+new[lo];lo+=1
  desc=codes[tag];size=2*(1+((desc>>8)&3))
  result+=desc.to_bytes(7 if desc&128 else 3,'little')
  result+=new[lo:lo+size];lo+=size
 assert lo==hi
bounds.append(len(result))
assert off(m)==nb
restored=struct.pack('<2I',0x334c5959,m)+pack('I',bounds[::256])+pack('H',[v-bounds[j&~255]for j,v in enumerate(bounds)])+result
assert restored==L
print('original byte match',hashlib.sha256(restored).hexdigest())
