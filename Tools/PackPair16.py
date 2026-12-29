"""Repack each immutable pairing directory as a bitmap array + exact quadratic-predicted 16-bit residuals."""
from pathlib import Path as P
import hashlib,struct,sys
source=P(sys.argv[1]).read_bytes()
if struct.unpack_from('<I',source)[0]==0x31524759:
    import runpy
    original=runpy.run_path(str(P(__file__).with_name('RebuildAdaptive.py')))
    assert P(sys.argv[1]).name=='Pairing.yyp'
    source=original['pair_table'](P(sys.argv[1]).parent)
assert hashlib.sha256(source).hexdigest()=='e7201c07e79aebb412054270b437111eaa295561cc362ef8fa2ec67b7603222e'
magic,n,seed,count,alltags=struct.unpack_from('<5I',source)
rows=(n+63)//64
masks=bytearray()
base=bytearray()
for i,(pos,mask) in enumerate(struct.iter_unpack('<IQ',source[20:20+rows*12])):
 base+=(pos-((i*(i+118478))>>12)).to_bytes(2,'little')
 masks+=mask.to_bytes(8,'little')
compact=struct.pack('<I',0x36524759)+source[4:20]+masks+base+source[20+rows*12:]
out=P(sys.argv[2]);assert out.resolve()!=P(sys.argv[1]).resolve()
out.write_bytes(compact)
b=out.read_bytes()
t=20+rows*8
original=bytearray(struct.pack('<I',0x33524759)+b[4:20])
for i in range(rows):
 original+=struct.pack('<I',struct.unpack_from('<H',b,t+2*i)[0]+((i*(i+118478))>>12))+b[20+8*i:28+8*i]
original+=b[20+rows*10:]
assert original==source
print('byte-identical pairing roundtrip',len(source),len(b),hashlib.sha256(b).hexdigest())
