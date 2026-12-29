"""Build the supplemental complete-term index. Requires NumPy only at build time.
The independent data file inherits CC BY-SA 4.0. See Resources/WowType-NOTICE.txt.
Usage: python3 -IB Tools/BuildRecall.py words.lm .build/terms.bin
"""
from pathlib import Path
import sys,hashlib,struct,math,collections
sys.path.insert(0,str(Path(__file__).resolve().parent))
import BuildWordLinks as WL
from TermReadings import resolve
import numpy as np
resource=Path(__file__).resolve().parent.parent/'Resources'
base=resource/'Adaptive/c.bin'
d=base.read_bytes()
assert hashlib.sha256(d).hexdigest()=='db8326c6c96e9b0e9b42af4577125f00ff5c89584a46b4d0393c147a83fb8ad8'
ns,n=struct.unpack_from('<II',d)
def spell(s):
    t=''
    while s:
        t=chr(96+s%27)+t
        s//=27
    return t
keys={j&511:spell(s)for s,j in struct.iter_unpack('<II',d[8:8+8*ns])}
chars=[(chr(c),keys[k])for c,k in struct.iter_unpack('<HH',d[8+8*ns:8+8*ns+4*n])]
lookup={e:i for i,e in enumerate(chars)}
readings=collections.defaultdict(dict)
explicit={}
for g in ['Pinyin','Words']:
    for ln in (resource/(g+'.tsv')).read_text(encoding='utf-8').splitlines():
        code,w,m=ln.split('\t')
        py=code.split("'")
        if len(w)!=len(py):continue
        if 3<=len(w)<=4 and all(q in lookup for q in zip(w,py)):
            explicit[w]=max(explicit.get(w,(0,())),(int(m),tuple(lookup[q]for q in zip(w,py))))
        for h,k in zip(w,py):
            if (h,k)in lookup:readings[h][k]=max(readings[h].get(k,0),int(m))
preferred={c:lookup[c,max(o,key=o.get)]for c,o in readings.items()}
words,left,right,_,_=WL.source(Path(sys.argv[1]))
degree=np.bincount(left,minlength=len(words))+np.bincount(right,minlength=len(words))
freq=WL.readings(base)
# Keep separate caps for three- and four-syllable entries. Store indices
# into the existing syllable table rather than another string or text pool.
alpha='abcdefghjklmnopqrstwxyz'
forms=set('子头手心面车机店器件盘衣板房书号包地单天票组员纸药表文师卡力杯架茶罐瓶鞋轮门图道站球工箱柜油饭灯码网帽刀带线具室货馆会班粉酒钱场料筒键课台路声桥市省夹果人部口间章屏管簿袋窗池套笔材楼锅床座锁碗盒厅所区厂院装杆证点巾伞壳匙')
buckets=collections.defaultdict(list)
for w,x in zip(words,degree):
    n=len(w)
    if not 3<=n<=4:continue
    if w in explicit:q=explicit[w][1]
    elif all(c in preferred for c in w):q=tuple(preferred[c]for c in w)
    else:continue
    sounds=resolve(w,[chars[k][1]for k in q])
    # An absent reading in the original character bank must not silently
    # turn into a different syllable. It can still use the dialogue table.
    if not all(x in lookup for x in zip(w,sounds)): continue
    q=tuple(lookup[x]for x in zip(w,sounds))
    idx=0
    for k in q[-3:]:idx=idx*23+alpha.index(chars[k][1][0])
    weight=round(6*math.log2(min(256,int(x))+1))
    if w in freq:weight+=max(0,27-freq[w]//6)
    if w[-1]in forms:weight+=18
    if w in explicit:weight+=3
    if weight<5:continue
    buckets[idx,n].append((weight,q))
off=[];items=[]
for idx in range(23**3):
    off.append(len(items))
    for n in [3,4]:
        limit=3 if n==3 else 6
        for score,q in sorted(buckets[idx,n],reverse=True)[:limit]:
            items.append(sum(a<<(13*j) for j,a in enumerate(q))|((n-3)<<52)|(score<<53))
off.append(len(items))
from PackRecall import encode
out=encode(off,items)
print(len(items),len(out),hashlib.sha256(out).hexdigest())
Path(sys.argv[2]).write_bytes(out)
