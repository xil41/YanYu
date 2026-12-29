"""Build the 0.5.19 supplementary whole-word and one-key completion table.
Run: python3 -IBS Tools/BuildRareWords.py /path/dicts.zip /path/words.lm Resources/Adaptive/rare.bin
Inputs: Rime Wanxiang Chinese dictionary, WowType word model, shipped Lattice.
The generated data, independent of the MIT source, is CC BY-SA 4.0.
See NOTICE.md and Resources/{Wanxiang,WowType}-NOTICE.txt for provenance.
"""
import collections, functools, hashlib, io, math, struct, sys, unicodedata, zipfile
from pathlib import Path

DIGEST = 'bf3d930084092dc45502abebe1a6576258fd03bfd8dc0a697c5d12e972cc7e5d'
N = 131072
LIMIT = 1450 * 1024
MASK64 = (1 << 64) - 1
PAIR = (25, 33, 37, 40, 43, 46, 49, 52, 55, 58, 61, 65, 69, 74, 80, 88)
WIDTH = (0, 3, 4, 6, 8)
base = Path(__file__).resolve().parents[1] / 'Resources'

@functools.lru_cache(None)
def spell(s):
    s = unicodedata.normalize('NFD', s).replace('u\u0308', 'v')
    s = ''.join(c for c in s if 'a' <= c <= 'z')
    if s.startswith(('jv','qv','xv','yv')): s = s[0]+'u'+s[2:]
    return s

def core():
    data = (base/'Lattice.yyp').read_bytes()
    magic, count = struct.unpack_from('<II', data)
    assert magic == 0x324C5959
    pos = 8 + 65537*4
    keys = set()
    for _ in range(count):
        end = pos + data[pos]
        keys.add(data[pos+3:pos+3+data[pos+1]].decode('ascii'))
        pos = end
    assert len(keys) == count and pos == len(data)
    return keys

def lookup_key(raw):
    h = 0
    for c in raw: h = ((h + ord(c)) * 0x9e3779b97f4a7c15) & MASK64
    return ((h ^ (h >> 29)) >> 47) & (N - 1)

def support(path):
    # Number of distinct left and right neighbours in the offline word model.
    # A generic language prior only; the resulting table carries no history.
    raw = path.read_bytes()
    if hashlib.sha256(raw).hexdigest() != '42cb7c4a7cededa29b1a9ff105530085529fefff96535cc051341ebd51605dbe':
        raise ValueError('Expected WowType words.lm 2026.11.09. See NOTICE.md')
    magic,ver,n,total = struct.unpack_from('<4sIII',raw)
    assert (magic,ver,n,total)==(b'WTLM',1,346126,4000000)
    i, words = 16, []
    for _ in range(n):
        length = raw[i]
        words.append(raw[i+1:i+1+length].decode())
        i += 1 + length
    i += n*4
    off = struct.unpack_from('<%dI' % (n+1),raw,i)
    i += 4*(n+1)
    degree = [b-a for a,b in zip(off,off[1:])]
    for (r,) in struct.iter_unpack('<I',memoryview(raw)[i:i+4*total]):
        degree[r] += 1
    assert sum(degree) == total*2
    return dict(zip(words,degree))

def terms(path,model):
    if hashlib.sha256(path.read_bytes()).hexdigest() != DIGEST:
        raise ValueError('Expected Wanxiang Simplified dicts.zip 2026-12-28. See NOTICE.md')
    seen = core()
    degrees = support(model)
    # Keep the cutoff used by SentenceTables, so independently attested
    # supplements can never outrank an equally spelled core word by this boost.
    grade = (0, 0, 195, 675, 870)
    best = {}
    for name in ('zi', 'jichu'):
        with zipfile.ZipFile(path) as z, io.TextIOWrapper(z.open('dicts/'+name+'.dict.yaml'),encoding='utf-8') as src:
            for line in src:
                row = line.rstrip().split('\t')
                if len(row)!=3: continue
                w,p,f = row
                n = len(w)
                if not 1<=n<=4 or not f.isdigit(): continue
                v = int(f)
                if v < (200, 48, 410, 565)[n-1] and w not in degrees: continue
                if not all(0x4e00<=ord(c)<=0x9fff for c in w): continue
                sy = tuple(map(spell,p.split()))
                if len(sy)!=n or not all(1<=len(s)<=6 for s in sy): continue
                k = ''.join(sy)
                if not 2<=len(k)<=20: continue
                if n==1: v = v**0.89
                if k not in seen and n>=2 and v<grade[n] and degrees.get(w):
                    # Cap cross-corpus support before the core's frequency tier.
                    richness = min(1.0, math.log2(1 + degrees[w])/9)
                    v = round(grade[n]*min(0.999, v/grade[n]+0.60+0.50*richness))
                if k not in best or best[k][0] < v: best[k] = (v,w,sy)
    # Store only the strongest continuation per prefix among frequent terms.
    # A lexical item may serve both query forms; never duplicate the record.
    hot = {}
    for k, (v,w,sy) in best.items():
        if v >= 1050 and len(k)>2:
            prefix = k[:-1]
            if prefix not in hot or best[hot[prefix]][0]<v: hot[prefix]=k
    preferred = set(hot.values())
    # Include high-frequency items unconditionally. Supplement weak, missing
    # whole words by independently balancing the prior for each term length.
    # Exclude the shortest, most ambiguous readings from this secondary pass.
    todo = [(k,item) for k,item in best.items() if k in preferred or
            (k not in seen and len(item[1])>=2 and len(k)>=4)]
    def priority(x):
        k,(v,w,_)=x
        return (k in preferred, v / grade[len(w)] if len(w)>1 else 0, v)
    todo.sort(key=priority,reverse=True)
    print('Candidate counts', len(todo), 'priority continuations', len(preferred))
    return todo

# Low-bit tag, tag width, word length, score base, score width,
# bits for the first character/reading pair, bits for each remaining pair.
# Different widths retain all scores, including the rare wide fallback rows.
formats=[
(0,2,3,51,1,9,10),
(1,2,4,53,1,10,9),
(2,3,3,50,4,11,11),
(6,3,4,53,1,11,11),
(3,3,2,0,4,13,12),
(7,5,4,52,4,11,12),
(15,5,3,50,6,13,12),
(31,6,1,0,7,13,13),
(63,7,2,0,4,13,13),
(127,7,3,50,6,13,13),
(23,5,4,0,7,13,13)]

def compact(data, newIDs):
    row = int.from_bytes(data,'little')
    n = (row&3)+1
    count = 4 if n==2 else 7
    score = (row >> 2) & ((1<<count)-1)
    old = row >> (2+count)
    ids = [newIDs[(old>>(13*i)) & 8191] for i in range(n)]
    for op,bits,length,start,s,w,m in formats:
        if length!=n or not 0 <= score-start < 1<<s: continue
        if ids[0] >= 1<<w or (n>1 and max(ids[1:]) >= 1<<m): continue
        value = op | ((score-start)<<bits) | (ids[0]<<(bits+s))
        for i in range(1,n): value |= ids[i]<<(bits+s+w+(i-1)*m)
        return value.to_bytes((bits+s+w+(n-1)*m+7)//8,'little')
    raise ValueError('Unrepresentable whole-word row')

def encode(items, limit):
    # Every symbol identifies both the character and its reading. This compact
    # coding lets the engine compare all letters exactly despite bucket collisions.
    lex = {}
    payload = [[] for _ in range(N)]
    used = 32 + 32768*2 + 128*4 + 8
    for k,(v,w,sy) in items:
        n = len(w)
        new = list(zip(w,sy))
        fresh = len(set(new).difference(lex.keys()))
        if len(lex)+fresh > 8192: continue
        if used + 8*fresh + WIDTH[n] > limit: break
        ids = [lex.setdefault(t,len(lex)) for t in new]
        value = max(1,min(127,round(math.log(v)*8)))
        if n == 2: value = max(i for i,a in enumerate(PAIR) if a<=value)
        row = sum(t<<(13*j) for j,t in enumerate(ids))
        row = ((row << (4 if n==2 else 7) | value) << 2) | (n-1)
        b = lookup_key(k[:-1])
        payload[b].append((v,k,w,row.to_bytes(WIDTH[n],'little')))
        used += 8*fresh+WIDTH[n]
    assert used<=limit
    # Sort symbols by actual use, before packing shorter codes for common IDs.
    freq = collections.Counter()
    for group in payload:
        for v,k,w,entry in group:
            row = int.from_bytes(entry,'little')
            row >>= 6 if len(w)==2 else 9
            freq.update((row>>(13*j))&8191 for j in range(len(w)))
    oldIDs = sorted(range(len(lex)), key=lambda i: (-freq[i],i))
    newIDs = {s:i for i,s in enumerate(oldIDs)}
    # The selection budget above intentionally uses the old widths. Only
    # serialization changes. A signed anchor absorbs the minimum residual
    # in each block, so no per-bucket sign or full-width offset is needed.
    base_offsets, offsets, data = [], bytearray(), bytearray()
    for i in range(0,N,64):
        group_offsets = []
        for j,group in enumerate(payload[i:i+64]):
            group_offsets.append(len(data)-8*j)
            for _,_,_,entry in sorted(group,reverse=True): data+=compact(entry,newIDs)
        anchor = min(group_offsets)
        base_offsets.append(anchor)
        offsets.extend(o-anchor for o in group_offsets)
    symbol = bytearray()
    keys = list(lex)
    for old in oldIDs:
        ch,sy = keys[old]
        key=sum((ord(x)-96)<<(5*i) for i,x in enumerate(sy))
        symbol+=struct.pack('<Q',key | ((5*len(sy))<<32) | (ord(ch)<<48))
    used=32 + N + (N//64)*4 + len(symbol) + len(data) + 8
    header=struct.pack('<8I',0x34575259,used,len(lex),len(data),N,sum(map(len,payload)),64,8)
    image=header+struct.pack('<%di'%len(base_offsets),*base_offsets)+bytes(offsets)+symbol+data+bytes(8)
    assert len(image)==used
    print('Symbols',len(lex),'Words',sum(map(len,payload)),'max bucket',max(map(len,payload)),'bytes',used)
    print('Length histogram',collections.Counter(len(w) for group in payload for _,_,w,_ in group))
    return image,payload

if __name__=='__main__':
    source,model,target=map(Path,sys.argv[1:])
    if target.resolve() in (source.resolve(),model.resolve()):raise ValueError('Cannot overwrite source')
    image,_=encode(terms(source,model),LIMIT)
    target.write_bytes(image)
    print(hashlib.sha256(image).hexdigest())
