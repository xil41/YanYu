"""Lossless abbreviation postings. No uncompressed copy is needed at runtime."""
import struct
from bisect import bisect_right

# The c.bin reading bank is sorted by first letter, with at most 362
# character/reading pairs for any one initial. A bucket identifies the last
# three initials; store only the zero-based index within each initial.
STARTS=(0,39,243,537,756,790,925,1102,1320,1650,1766,2050,2233,2331,2342,2478,2654,2722,3045,3219,3359,3607,3958,4320)
N=23**3
def encode(off,items):
    assert len(off)==N+1 and off[0]==0 and off[-1]==len(items)
    head=bytearray()
    body=bytearray()
    for b in range(N):
        pos=len(body)
        abc=(b//529,b//23%23,b%23)
        n3=n4=0
        for item in items[off[b]:off[b+1]]:
            n=3+((item>>52)&1)
            q=[(item>>(13*i))&8191 for i in range(n)]
            score=item>>53
            assert 5<=score<=88
            assert tuple(bisect_right(STARTS,x)-1 for x in q[-3:])==abc
            a,c,d=(x-STARTS[i] for x,i in zip(q[-3:],abc))
            if n==3:
                assert not n4
                n3+=1
                # 89 * 362^3 fits within 32 bits.
                body.extend(struct.pack('<I',((score*362+a)*362+c)*362+d))
            else:
                assert q[0]<4320
                n4+=1
                value=(score<<40)|(q[0]<<27)|(a<<18)|(c<<9)|d
                body.extend(value.to_bytes(6,'little'))
        assert n3<=3 and n4<=6 and pos<(1<<19)
        head.extend((pos|(n3<<19)|(n4<<21)).to_bytes(3,'little'))
    # Padding at the end permits one fixed-width 8-byte load of a 6-byte record.
    return bytes(head+body+b'\x00\x00\x00')
