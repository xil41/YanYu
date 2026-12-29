"""Compile the optional conversation patterns. Only reads shipped dictionaries."""
from pathlib import Path as P
import sys,collections,struct,hashlib
sys.path.insert(0,str(P(__file__).resolve().parent))
from TermReadings import resolve
src=P(__file__).resolve().parent.parent/'Resources'
out=P(sys.argv[1])
alpha='abcdefghjklmnopqrstwxyz'
data=(src/'Adaptive/c.bin').read_bytes()
def spell(code):
    key=''
    while code:
        key=chr(96+code%27)+key
        code//=27
    return key
ns,nr=struct.unpack_from('<II',data)
sy={spell(c):i&511 for c,i in struct.iter_unpack('<II',data[8:8+8*ns])}
def read(p):
    for line in (src/p).read_text(encoding='utf-8').splitlines():
        if not line.strip() or line.startswith('#'):continue
        k,v=line.split('\t')
        yield k,v.split()
lex=dict(read('CommonTerms.tsv'))
classes={k:i for i,k in enumerate(lex)}
pats=list(read('CommonOrder.tsv'))
# Grammatical closure of the independent category rules: permit
# an explicit subject or temporal modifier, and a final particle.
variants={}
def add(z,p):
    q=tuple(p);variants[q]=max(variants.get(q,0),int(z))
for z,pattern in pats:
    z=int(z); add(z,pattern)
    if len(pattern)>5:continue
    if pattern[0] not in {'who','owner','family','group','people','kind','day','period','calendar','future','hour','past'}:
        add(z-20,['who']+pattern)
    if pattern[0] in {'day','period','when','soon','future','later','calendar','nowdoing','unite','available'}:
        add(z-10,['who']+pattern)
    if pattern[0] in {'who','unite','go','wish','intend','routine','soon','modal'}:
        for t in ['day','period','future','calendar']:add(z-15,[t]+pattern)
for p,z in list(variants.items()):
    if p[-1] in {'end','question','askitem','apology','opinion','length','bound','hour'}:continue
    for t in ['end','question']:add(z-10,list(p)+[t])
pats=[(z,list(q)) for q,z in variants.items()]
voc={w for group in lex.values() for w in group}
freq=collections.defaultdict(dict);known={}
for group in ('Pinyin','Words'):
    for line in (src/(group+'.tsv')).read_text(encoding='utf8').splitlines():
        k,w,count=line.split('\t')
        ps=k.split("'");count=int(count)
        if len(ps)!=len(w) or any(x not in sy for x in ps):continue
        if w in voc:known[w]=max(known.get(w,(0,[])),(count,ps))
        for c,key in zip(w,ps):
            freq[c][key]=max(freq[c].get(key,0),count)
pron={c:max(v,key=v.get) for c,v in freq.items()}
pron.update(dict(zip('了没很的得还想说过帮谁都再着去听点要给下快刚从看会等能觉长家去地','le mei hen de de hai xiang shuo guo bang shei dou zai zhe qu ting dian yao gei xia kuai gang cong kan hui deng neng jue chang jia qu di'.split())))
bins=collections.defaultdict(list)
unsupported=collections.Counter()
for k,ws in lex.items():
    for i,w in enumerate(dict.fromkeys(ws)):
        if not (1<=len(w)<=4):unsupported['length']+=1;continue
        p=known[w][1] if w in known else [pron.get(c)for c in w]
        p=resolve(w,p)
        if w=='得' and k in ('modal','forward','wish','intend'):p=['dei']
        if any(x not in sy for x in p):unsupported['pinyin']+=1;continue
        b=0
        for s in p[-3:]:b=b*23+alpha.index(s[0])
        b+=[0,0,23,552,552][len(w)]
        unused=[0]*(4-len(p))
        bins[b].append([*map(ord,w),*unused,*map(sy.get,p),*unused,classes[k],min(30,i)])
edges=collections.defaultdict(list)
priority={};nodes={():0}
for z,p in pats:
    seq=tuple(classes[k]for k in p)
    for i in range(len(seq)):
        u=seq[:i+1]
        if u not in nodes:nodes[u]=len(nodes)
    priority[seq]=max(priority.get(seq,0),int(z))
prefix={p[:-1]for p in nodes if p}
for p,j in nodes.items():
    if not p:continue
    edges[p[-1]].append((nodes[p[:-1]],j if p in prefix else 0,priority.get(p,0)))
def pack(groups,n):
    rows=[];off=[]
    for i in range(n):
        off.append(len(rows));rows.extend(sorted(groups[i]))
    off.append(len(rows))
    return off,[z for r in rows for z in r]
starts,ws=pack(bins,12719)
groups,arcs=pack(edges,len(classes))
items=[0x5943,len(classes),len(ws)//10,len(arcs)//3,*starts,*groups,*ws,*arcs]
flags=[0]*(max(nodes[q]for q in prefix)+1)
for category,rows in edges.items():
    for source,_,__ in rows:flags[source]|=1<<(category%64)
payload=struct.pack('<%dH'%len(items),*items)+struct.pack('<%dQ'%len(flags),*flags)
out.write_bytes(payload)
print('class/term/edge counts',items[1:4],'omitted',unsupported,'bytes',len(payload),hashlib.sha256(payload).hexdigest())
