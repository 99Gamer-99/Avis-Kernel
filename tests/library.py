"""Validate bounded DSO mappings through real ld.so and a PIE consumer."""
from pathlib import Path
import re
import struct
import sys

import apps
from apps import require
import dynamic
import guest
import slides
import variants

VM = 'src/vma.goose'
VOL = Path('build/library.avfs')
PROG = Path('build/dyn-map')
CASES = [
    ('lib-anon',VM,'((flags & 32) != 0 || prot != 5)','(prot != 5)','exit 13'),
    ('lib-protect',VM,'(prot & 6 & ~old)','(prot & 2 & ~old)','exit 14'),
    ('lib-data',VM,'bits != 5 || offset < lo','bits == 6 || offset < lo','exit 15'),
    ('lib-exec-only',VM,'|| prot != 5)','|| prot == 0)','exit 17'),
    ('lib-magic',VM,'elf32(file,0) != 0x464c457f || ','','exit 30'),
    ('lib-machine',VM,' || elf16(file,18) != 62','','exit 31'),
    ('lib-kind',VM,'elf16(file,16) != 3 || ','','exit 32'),
    ('lib-stack',VM,'tag == 0x6474e551 &&','tag == 0x6474e550 &&','exit 33'),
    ('lib-wx',VM,'bits > 6','bits > 7','exit 34'),
    ('lib-align',VM,'align != PAGE','align == 0','exit 35'),
    ('lib-overlap',VM,'if va < limit','if va < limit && false','exit 36'),
    ('lib-dynamic',VM,'dynamic >= 0 || size < 16','size < 16','exit 37'),
    ('lib-overrun',VM,'size > mem || va >=','va >=','exit 38'),
    ('lib-offset',VM,'va%PAGE != off%PAGE','false','exit 39'),
    ('lib-writable',VM,'(prot & 6 & ~old)','(prot & 4 & ~old)','exit 20'),
    ('lib-base','src/application.goose','if debug && !pie','if debug','fixed DSO'),
]


def volume():
    page = 4096
    data = bytearray(3*page)
    data[page] = ord('Z')
    header = b'\x7fELF\x02\x01\x01'
    struct.pack_into('<16sHHIQQQIHHHHHH',data,0,header,3,62,1,0,64,0,0,64,56,5,0,0,0)
    for i,(tag,bits,at,size) in enumerate([(1,4,0,page),(1,5,page,page),(1,6,page*2,page),
                                            (2,6,page*2,16),(0x6474e551,6,0,0)]):
        struct.pack_into('<IIQQQQQQ',data,64+i*56,tag,bits,at,at,0,size,size,page)
    extra = [(0,1,'good',bytes(data))]
    a,b,c,d,e = range(64,64+5*56,56)
    changes = [(0,'B',0),(18,'H',3),(16,'H',2),(e+4,'I',7),(c+4,'I',7),
               (a+48,'Q',8),(b+16,'Q',0),(e,'I',2),(b+40,'Q',page-1),
               (a+8,'Q',1),(32,'Q',2**64-1),(56,'H',33),(d+16,'Q',0),
               (c+8,'Q',2**64-1)]
    for i,(at,fmt,value) in enumerate(changes):
        bad = data.copy()
        struct.pack_into('<'+fmt,bad,at,value)
        # Isolate each fault. A shifted first offset must still end before RX.
        if i==9:
            struct.pack_into('<Q',bad,a+32,page-1)
        if i==7:
            bad[e:e+56] = data[d:d+56]
        extra.append((0,1,'bad'+chr(65+i),bytes(bad)))
    dynamic.volume(VOL,'',extra)


def probe(qemu,kernel,label):
    samples = []
    for _ in range(5 if label in ('lib-base','all') else 1):
        out = guest.run(qemu,kernel,[VOL,PROG,apps.HELLO],'avis-run dyn',shift=0,
                        relocate=slides.relocated if kernel==slides.IMAGE else None)
        m = re.fullmatch(rb'APP BEGIN\n(.{0,3})\nAPP EXIT (\d+) REAP ([1-9]\d*) OK\n'
                         +re.escape(apps.success(apps.HELLO)),out,re.S)
        require(m and int(m[3])>50,'bad guest or follow-up')
        if m[2]!=b'0':
            return 'exit '+m[2].decode()
        require(len(m[1])==3,'missing samples')
        samples.append(m[1])
    if len(samples)>1:
        for col,name in enumerate(('PIE','ld','DSO')):
            if len({s[col] for s in samples})==1:
                return 'fixed '+name
    return 'OK'


def main(goose,qemu):
    volume()
    for kernel in ('avis-kernel',slides.IMAGE):
        result = probe(qemu,kernel,'all')
        require(result=='OK',result)
        print('Library',kernel,'five boots, PIE/ld/libm, 14 invalid DSOs, private RX and fork OK',flush=True)
    variants.run(goose,qemu,__file__,CASES)


if __name__=='__main__':
    if sys.argv[1]=='probe':
        result = probe(*sys.argv[2:])
        print(result)
        sys.exit(int(result!='OK'))
    main(*sys.argv[1:])
