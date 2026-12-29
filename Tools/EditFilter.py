"""Rebuild the optional, negative-only filter for Pinyin and Words edits."""
import hashlib,sys
from pathlib import Path
root=Path(__file__).resolve().parent.parent/'Resources'
data=bytearray(2*65536)
for p,name in enumerate(('Pinyin','Words')):
    for ln in (root/(name+'.tsv')).read_bytes().splitlines():
        key=ln.split(b'\t',1)[0].replace(b"'",b'')
        n=len(key)
        if n<3:continue
        code=n<<40|key[0]<<32|key[1]<<24|key[2]<<16|key[-2]<<8|key[-1]
        ix=((code*0x9e3779b97f4a7c15)&((1<<64)-1))>>45
        data[p*65536+ix//8]|=1<<(ix%8)
print(len(data),hashlib.sha256(data).hexdigest())
Path(sys.argv[1]).write_bytes(data)
