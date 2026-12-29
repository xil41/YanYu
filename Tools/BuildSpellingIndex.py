"""Compile the spellings of the existing Lattice data into a reverse acyclic automaton.
Run from the project root with Python 3. No additional dictionaries are used.
"""
import struct
from pathlib import Path
root=Path(__file__).resolve().parents[1]/'Resources'
source=(root/'Lattice.yyp').read_bytes()
assert struct.unpack_from('<I',source)[0]==0x324c5959
i=8+65537*4
tree={}
while i<len(source):
    size,length,words=source[i:i+3]
    node=tree
    for letter in source[i+3:i+3+length][::-1]:
        assert 97<=letter<=122
        node=node.setdefault(letter-97,{})
    assert 26 not in node
    node[26]=i-(8+65537*4)
    i+=size
assert i==len(source)
states,arcs,groups=[],[],[]
intern={}
def compile_state(node):
    mask=0
    offset=0
    if 26 in node:
        groups.append(node[26])
        mask=1<<31
        offset=1
    edges=[]
    for k in sorted(node):
        if k==26:continue
        mask |= 1<<k
        dest,leaves=compile_state(node[k])
        edges.append((dest,offset))
        offset+=leaves
    key=(mask,tuple(edges))
    if key not in intern:
        intern[key]=len(states)
        states.append((mask,len(arcs)))
        arcs.extend(edges)
    return intern[key],offset
start,count=compile_state(tree)
assert count==len(groups)==struct.unpack_from('<I',source,4)[0]
# A 17 bit destination and 15 bit cumulative rank fit in one word. Only the
# final few states have very large ranks; store those few full ranks separately.
assert len(states)<1<<17 and start==len(states)-1
root_arc=next(i for i,a in enumerate(arcs) if a[1]>=32768)
assert all(v<32768 for _,v in arcs[:root_arc])
with (root/'Spelling.yyp').open('wb') as output:
    output.write(struct.pack('<6I',0x31535959,len(source),len(states),len(arcs),len(groups),root_arc))
    for mask,first in states:output.write(struct.pack('<II',mask,first))
    for dest,rank in arcs:output.write(struct.pack('<I',dest|((rank&32767)<<17)))
    for _,rank in arcs[root_arc:]:output.write(struct.pack('<I',rank))
    for o in groups:output.write(struct.pack('<I',o))
print('states',len(states),'arcs',len(arcs),'groups',count)
