"""Self-contained Type 2 fixtures. All data is generated locally."""
from functools import lru_cache
from hashlib import shake_256
import lzma
from pathlib import Path
from struct import pack, pack_into, unpack_from
import zlib

from .make_fixture import meta, program

GOOD=('large-zlib','large-xz')
BAD=('node-limit','file-limit','output-limit','meta-ref','meta-cut','frag-ref',
     'frag-range','xz-check','xz-footer','deflate-check','deflate-code','duplicate')
ABSENT=(1<<64)-1


def compress(data,xz):
    if xz:
        return lzma.compress(data,format=lzma.FORMAT_XZ,check=lzma.CHECK_CRC32,
                             filters=[dict(id=lzma.FILTER_LZMA2,dict_size=4096)])
    return zlib.compress(data,9)


def metadata(body):
    return b''.join(meta(body[i:i+512]) for i in range(0,len(body),512))


def ref(offset):
    return offset//512*514,offset%512


@lru_cache(None)
def build_large(case):
    xz=case not in ('large-zlib','output-limit','file-limit','deflate-check','deflate-code')
    app=program(Path('build/app-code').read_bytes())
    if case=='libc': app=Path('build/hello-libc').read_bytes()
    blocks=bytearray()
    records=bytearray()
    entries=bytearray()
    files=30 if case=='node-limit' else 29
    pattern=(b'avis boundary tests 0123456789 abcdefghijklmnopqrstuvwxyz\n'*80)[:4096]
    compressed=compress(pattern,xz)
    assert (compressed[24]==224 if xz else (compressed[2]&7)==5)
    for i in range(files+1):
        start,off=ref(len(records))
        name=b'AppRun' if i==files else ('payload-%02d.bin'%i).encode()
        if case=='duplicate' and i==1: name=b'payload-00.bin'
        entries+=pack('<IIIHhHH',0,start,i+1,off,0,2,len(name)-1)+name
        records+=pack('<4HII',2,0o755 if i==files else 0o644,0,0,0,i+1)
        if i==files:
            records+=pack('<4I',96+len(blocks),int(case=='frag-ref'),0,len(app))
            full=len(app)//4096
            records+=pack('<I',(1<<24)|4096)*full
            blocks+=app[:4096*full]
            app=app[4096*full:]
            assert app
            break
        n=15 if i<17 else 10
        if case=='file-limit' and i==17: n=513
        if case=='output-limit' and i>=17: n=65
        if case=='node-limit' and i==29: n=1
        records+=pack('<4I',96+len(blocks),0xffffffff,0,4096*n)
        for j in range(n):
            if i<17:
                block=shake_256(pack('<II',i,j)).digest(4096)
                size=(1<<24)|4096
            else:
                block=bytearray(compressed)
                if i==17 and not j and case=='deflate-check': block[-1]^=1
                if i==17 and not j and case=='deflate-code': block[2]|=6
                size=len(block)
            records+=pack('<I',size)
            blocks+=block
    frag=bytearray(app if case=='libc' else compress(app,xz))
    frag_at=96+len(blocks)
    if case=='xz-check': frag[-28]^=1
    if case=='xz-footer': frag[-12]^=1
    blocks+=frag
    count=files+2
    block,offset=ref(len(records))
    records+=pack('<4HIIIIHHI',1,0o755,0,0,0,count,0,2,len(entries)+3,0,count+1)
    if case=='meta-ref': pack_into('<I',entries,4,1)
    inode=bytearray(metadata(records))
    if case=='meta-cut': pack_into('<H',inode,514,0xa001)
    it=96+len(blocks)
    dt=it+len(inode)
    directory=metadata(entries)
    fragmeta=dt+len(directory)
    fragtable=fragmeta+18
    ids=fragtable+14
    sb=pack('<5I6H8Q',0x73717368,count,0,4096,1,4 if xz else 1,12,0xa01,1,4,0,
            block<<16|offset,ids+8,ids,ABSENT,it,dt,fragtable,ABSENT)
    tail=meta(pack('<QII',frag_at+int(case=='frag-range'),len(frag)+(1<<24 if case=="libc" else 0),0))+pack('<Q',fragmeta)
    tail+=meta(pack('<I',1000))+pack('<Q',ids-6)
    outer=bytearray(program(b'\x31\xff\xb8\x3c\0\0\0\x0f\x05').ljust(4096,b'\0'))
    outer[8:11]=b'AI\x02'
    return bytes(outer+sb+blocks+inode+directory+tail)


def direct_fragment(sq):
    off=unpack_from('<Q',sq,80)[0]
    descriptor=unpack_from('<Q',sq,off)[0]+2
    start,length=unpack_from('<QI',sq,descriptor)
    payload=sq[start:start+length]
    return lzma.decompress(payload) if sq[20]==4 else zlib.decompress(payload)
