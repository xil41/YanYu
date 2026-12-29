#!/usr/bin/env python3
"""Rebuild the six adaptive decoder tables from the unmodified resource set.

Run from the project root. The release hashes below identify this specific
reader and resource revision. Nothing is loaded from an installed input method.
"""
import argparse
import collections
import hashlib
import math
import os
from pathlib import Path
import random
import struct
import sys
import tempfile

SOURCE = {
    'Pinyin.tsv': 'a7fc87a0576123c83a4f7422c88ac03e8c757447e0ac786d6cd857a5a4a34bd7',
    'Words.tsv': 'd00ca0b9913839575bb14dad65eda9a10f9a1926901ddc0be2442bdb4999ed36',
    'Backoff.yyp': '6d58e12ef02e74a8fd28af8ef3d5af0377b732535904656e8fe65e9c0e232037',
    'Lattice.yyp': 'f6ba4b97d779df04104996d7df364157889ff90454c8c7a37bee4082e77d08d2',
    'Pairing.yyp': '1da7dd9866516ba3c36bcc62b53471bc7aa60879f8ac970a7fde85ed63c2b99c',
}
EXPECTED = {
    'c.bin': 'db8326c6c96e9b0e9b42af4577125f00ff5c89584a46b4d0393c147a83fb8ad8',
    'j256.bin': '48c10d9616a912d7248b709bb6b821d807797ab5de5c740fb206951501a266e9',
    'Backoff.yyp': '04a5e7ebe159c9bad0cbc4206f7c4b3e604327cb0a28ea4763497312cdfd1d27',
    'shape.bin': 'abe60318e070d6fc6fcc632e8ea21d6e7d68025f5c3881e4058de776c00a4370',
    'Bound.bin': 'a2dd562996af0c2c6bbc710f1304fbe00bd504cb31ada78026e1baf3309edcd8',
    'Pairing.yyp': 'e7201c07e79aebb412054270b437111eaa295561cc362ef8fa2ec67b7603222e',
}

def verify(directory, hashes):
    for name, expected in hashes.items():
        f = directory/name
        h = hashlib.sha256()
        with f.open('rb') as stream:
            for chunk in iter(lambda: stream.read(256*1024), b''):
                h.update(chunk)
        if h.hexdigest() != expected:
            extra = ' Check the macOS dictionary revision, or use --shape-file with a verified release table.' if name == 'shape.bin' else ''
            raise ValueError(f'{name}: SHA-256 mismatch ({h.hexdigest()}).'+extra)
        print(f'{name:14} {f.stat().st_size:10}  {expected}', flush=True)

def rows(src, table):
    with (src/(table+'.tsv')).open(encoding='utf-8') as f:
        for line in f:
            code, text, weight = line.rstrip('\r\n').split('\t')
            yield code, text, int(weight)

def bounds(src):
    """Reproduce PackTables.swift's group order, including distinct apostrophe cuts."""
    result = bytearray()
    for table in ('Pinyin','Words'):
        counts = [0]*(702*27)
        previous = None
        for code, _, _ in rows(src, table):
            if code == previous:
                continue
            previous = code
            key = code.replace("'",'')
            if len(key) < 2:
                continue
            slot = (ord(key[0])-97)*27 + ord(key[1])-96
            third = ord(key[2])-96 if len(key)>2 else 0
            counts[27*slot+third] += 1
        for start in range(0,len(counts),27):
            total = 0
            for i in range(start,start+27):
                total += counts[i]
                counts[i] = total
        result.extend(struct.pack('<%dH'%len(counts),*counts))
    return result

def pair_table(src):
    """Keep every 12-bit tag. Only zeroes in the first third are implicit."""
    data = (src/'Pairing.yyp').read_bytes()
    magic,span,salt0,salt1 = struct.unpack_from('<4I',data)
    assert magic == 0x31524759 and len(data) == 16+3*((3*span+1)//2)
    directory, tags = bytearray(), bytearray()
    pending = 0
    nnz = 0
    for i in range(span):
        if i % 64 == 0:
            mask, start = 0, nnz
        p = 16+i+i//2
        value = ((data[p] | data[p+1]<<8) >> (4*(i&1))) & 4095
        if value:
            mask |= 1 << (i&63)
            if nnz&1:
                tags.extend((pending & 255, (pending>>8) | ((value&15)<<4), value>>4))
            else:
                pending = value
            nnz += 1
        if (i&63) == 63 or i == span-1:
            directory.extend(struct.pack('<IQ',start,mask))
    # The pinned input and sparse prefix are both pair-aligned. The second
    # and third thirds can be copied verbatim with no per-tag unpack loop.
    assert span%2 == nnz%2 == 0 and len(tags)==3*nnz//2
    tags.extend(memoryview(data)[16+3*span//2:])
    tags.extend(b'\0\0')
    assert len(directory)==12*((span+63)//64)
    header = struct.pack('<5I',0x33524759,span,salt0,salt1,nnz+2*span)
    return header+directory+tags

def lattice(src):
    """Read the original Lattice layout, before the app's shared-index packing."""
    data = (src/'Lattice.yyp').read_bytes()
    magic,count = struct.unpack_from('<2I',data)
    assert magic == 0x324c5959
    p = 8+65537*4
    for _ in range(count):
        size,width,n = data[p:p+3]
        end = p+size
        key = data[p+3:p+3+width].decode('ascii')
        p += 3+width
        for _ in range(n):
            tag = struct.unpack_from('<H',data,p)[0]
            p += 3+4*bool(tag&128)
            width = 2*(1+((tag>>8)&3))
            text = data[p:p+width].decode('utf-16-le')
            p += width
            yield key, text, tag&127
        assert p == end
    assert p == len(data)

def vocabulary(src):
    alphabet = 'abcdefghjklmnopqrstwxyz'
    assert len(alphabet)==23
    sounds = collections.defaultdict(set)
    prior, direct = {}, {}
    for name in ('Words','Pinyin'):
        for code,text,w in rows(src,name):
            ps = tuple(code.split("'"))
            if len(ps)!=len(text) or len(text)>4 or any(not 0x4e00<=ord(c)<=0x9fff for c in text):
                continue
            if not all(k.isascii() and k.isalpha() and k.islower() for k in ps):
                continue
            for c,k in zip(text,ps):
                sounds[c].add(k)
            if len(text)==1 and name=='Pinyin':
                w //= 12
            prior[ps,text] = max(prior.get((ps,text),0),round(math.log(max(1,w))*8))
    for ps,text in prior:
        direct[''.join(ps),text] = ps

    def parse(text,key):
        if len(text)==1:
            return (key,) if key in sounds[text] else None
        for syllable in sorted(sounds[text[0]],key=lambda x:(-len(x),x)):
            if key.startswith(syllable):
                tail = parse(text[1:],key[len(syllable):])
                if tail:
                    return (syllable,)+tail
        return None

    observed = {}
    # Collapse duplicate entries before applying the frequency cutoff.
    scores = {(k,t):w for k,t,w in lattice(src)}
    for (key,text),w in scores.items():
        if w<52:
            continue
        ps = direct.get((key,text)) or parse(text,key)
        if ps and all(s[0] in alphabet for s in ps):
            observed[ps,text] = w
    del scores, direct, sounds
    chosen = {}
    for pair in prior.keys()|observed.keys():
        a,b = prior.get(pair,0),observed.get(pair,0)
        n = len(pair[1])
        if n == 1:
            w = round(.75*a+.25*b) if a else 0
        else:
            w = max(b,a+(9 if n==2 else 6))
        if w >= (0,36,62,58,54)[n]:
            chosen[pair] = w
    del prior, observed

    readings = sorted({entry for syllables,text in chosen for entry in zip(syllables,text)})
    syllables = sorted({s for s,_ in readings})
    assert len(syllables)<480 and len(readings)<8192
    ids = {s:i+30 for i,s in enumerate(syllables)}
    index = {entry:i for i,entry in enumerate(readings)}
    bins = collections.defaultdict(list)
    for (ps,text),w in chosen.items():
        bucket = 0
        for s in ps[-3:]:
            bucket = bucket*23+alphabet.index(s[0])
        code = (0,0,23,552,12719)[len(text)] + bucket
        bins[code].append((max(240-2*w,0),tuple(index[q] for q in zip(ps,text))))
    del chosen
    retro = ('zh','sh','ch')
    for bucket in range(23):
        singles = sorted(bins[bucket])
        for cost,(i,) in singles:
            s = readings[i][0]
            bins[24886+ids[s]].append((cost,(i,)))
            if s[:2] in retro:
                bins[24886+retro.index(s[:2])].append((cost,(i,)))
        bins[bucket] = singles[:24]
    flat,offsets,bases = [],[],[]
    for i in range(24886+513):
        if i%256==0:
            bases.append(len(flat))
        offsets.append(len(flat)-bases[-1])
        block = sorted(bins[i])
        if i>=24886:
            block = block[:12]
        for cost,seq in block:
            if len(seq)==1:
                flat.extend((cost,seq[0]))
            else:
                assert cost%2==0 and cost//2<8**len(seq)
                for j,v in enumerate(seq):
                    flat.append(v | (((cost//2)>>(3*j))&7)<<13)
    assert len(bases)==100 and len(offsets)==25399 and max(offsets)<65536
    out = bytearray(struct.pack('<2I',len(syllables),len(readings)))
    for s in syllables:
        code = 0
        for letter in s:
            code = code*27+ord(letter)-96
        out.extend(struct.pack('<2I',code,ids[s] | ((s[:2] in retro)<<16)))
    for s,c in readings:
        out.extend(struct.pack('<2H',ord(c),ids[s]))
    for ar,fmt in ((bases,'I'),(offsets,'H'),(flat,'H')):
        out.extend(struct.pack('<%d%s'%(len(ar),fmt),*ar))
    return out

def shape(src):
    """Quantized log likelihood differences only. No dictionary text in output."""
    def features(tokens):
        tri=[.4]*(27**3)
        ctx=[10.8]*(27**2)
        for key,w in tokens:
            state=0
            for b in key.encode('ascii')+bytes([96]):
                letter=b-96
                ctx[state]+=w
                tri[state*27+letter]+=w
                state=(state%27)*27+letter
        return [math.log(v/ctx[i//27]) for i,v in enumerate(tri)]

    def english():
        with Path('/usr/share/dict/words').open(encoding='utf-8',errors='ignore') as stream:
            for line in stream:
                key=line.strip().lower()
                if key.isascii() and key.isalpha() and 2<=len(key)<=18:
                    yield key,1.
        for section in (1,5,7,8):
            for path in sorted(Path('/usr/share/man/man'+str(section)).glob('*')):
                key=path.name.split('.')[0].lower()
                if key.isascii() and key.isalpha():
                    yield key,12.

    def pinyin():
        rng=random.Random(4198)
        lex,weights=[],[]
        for code,_,weight in rows(src,'Words'):
            key=code.replace("'",'')
            if key.isascii() and key.isalpha():
                lex.append(code.split("'"))
                weights.append(weight**.74)
        batch=rng.choices(lex,weights,k=380000)
        for i in range(0,len(batch),2):
            parts=batch[i]+batch[i+1]
            if not 2<=len(parts)<=9:
                continue
            for rate in (0,.44):
                token=''.join(s if rng.random()<rate else
                              s[:2] if s[:2] in ('zh','ch','sh') and rng.random()<.5
                              else s[0] for s in parts)
                yield token,1.

    en=features(english())
    zh=features(pinyin())
    return bytes(max(-16,min(16,round(4*(a-b))))&255 for a,b in zip(en,zh))

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--resources',type=Path,default=Path('Resources'))
    parser.add_argument('--output',type=Path,default=Path('.build/tables'))
    parser.add_argument('--shape-file',type=Path,help='Use a release-matched shape.bin instead of local English statistics')
    parser.add_argument('--check',action='store_true',help='Verify output hashes only')
    parser.add_argument('--background',action='store_true',help='Run the single rebuild thread at macOS background QoS')
    args=parser.parse_args()
    if not __debug__:
        parser.error('Run without -O, so format assertions remain active')
    if args.background:
        import ctypes
        if sys.platform!='darwin' or ctypes.CDLL(None).pthread_set_qos_class_self_np(0x09,0):
            parser.error('Unable to select macOS background scheduling')
    src=args.resources.resolve()
    dst=args.output.resolve()
    if args.check:
        verify(dst,EXPECTED)
        return
    if dst==src or src in dst.parents:
        parser.error('Output must be separate from original Resources')
    if any((dst/name).is_symlink() for name in EXPECTED):
        parser.error('Generate into an independent directory without symlinked output files')
    print('Checking original resources')
    verify(src,SOURCE)
    dst.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=dst,prefix='adaptive-') as folder:
        temp=Path(folder)
        sys.path.insert(0,str(Path(__file__).resolve().parent))
        from PackBackoff import pack
        pack(src,temp)
        generators={'Bound.bin':bounds,'Pairing.yyp':pair_table,
                    'c.bin':vocabulary,'shape.bin':shape}
        for name,worker in generators.items():
            print('Building',name,flush=True)
            data=args.shape_file.read_bytes() if args.shape_file and name=='shape.bin' else worker(src)
            (temp/name).write_bytes(data)
            del data
        print('Checking generated tables')
        verify(temp,EXPECTED)
        for name in EXPECTED:
            os.replace(temp/name,dst/name)

if __name__=='__main__':
    main()
