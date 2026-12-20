"""File mode changes on private AD01/02/03 drives and a full R/W/X matrix."""
from pathlib import Path
import signal
import struct
import sys
from tempfile import TemporaryDirectory

import ad03
import apps
from apps import require
import disk
import guest
from identity import verdict
import processes
import variants
import wide

PROG = Path('build/permissions')
FS = Path('build/permissions.avfs')
D = 'src/disk.goose'
CASES = [
    ('mode-query',D,'query && bits > 7','query && bits > 8','exit 21'),
    ('mode-special',D,'!query && bits > 511','!query && bits > 512','exit 23'),
    ('mode-root',D,'if id == 0 { return -1; }','if id == 0 { return 0; }','exit 26'),
    ('mode-save',D,'short_store(data,at,bits as i64);','short_store(data,at,420);','exit 31'),
    ('mode-open',D,'if !allowed(data,id,if access','if false && !allowed(data,id,if access','exit 33'),
    ('mode-lookup','src/files.goose','if !permits(dir as i64,FD_LOOKUP)','if false','exit 37'),
    ('mode-owner',D,'if elf16(data,at+2) != task_uid','if false','exit 41'),
    ('mode-avfs',D,'if nodes[id].kind == 1 { 4 } else { 5 }','if nodes[id].kind == 1 { 5 } else { 5 }','exit 62'),
    ('mode-image',D,'if bits == 0 || bits == 4','if bits == 0 || bits <= 4','exit 51'),
    ('mode-parent',D,'if !allowed(data,parent,3)','if !allowed(data,parent,1)','exit 57'),
    ('mode-group',D,'if elf16(data,k+4) == task_gid { 3 }','if elf16(data,k+4) == task_gid { 0 }','exit 11'),
    ('mode-group-loss',D,'if elf16(data,k+4) == task_gid { 3 }','if elf16(data,k+4) == task_gid { 6 }','exit 10'),
    ('mode-exec','src/process.goose','n.kind != 1 || !allowed(storage_ro,id,1)','n.kind != 1','exit 14'),
]


def ad02(entries,gen):
    data = bytearray(wide.BANK)
    struct.pack_into('<4s4B3H2xQQ',data,0,b'AD02',2,33,0,0,493,1000,1000,(2<<len(entries))-1,gen)
    for i,(name,bits) in enumerate(entries,1):
        start = 33+8*(i-1)
        struct.pack_into('<3Bx5H2x48s8H',data,i*512,1,0,len(name),8,bits,1000,1000,
                         256+i,name,*range(start,start+8))
        data[start*512:start*512+8] = b'Merhaba\n'
    return wide.seal(data)


def volume(fmt,new):
    if fmt=='AD01':
        data = disk.reference()
        struct.pack_into('<H',data,1024+6,0o641 if new else 0o644)
        return data
    def bank(gen,mode):
        if fmt=='AD02':
            return ad02([(b'data',mode)],gen)
        buf = ad03.snapshot(1024,{'data':b'Merhaba\n'},gen)
        struct.pack_into('<H',buf,512+6,mode)
        return ad03.seal(buf).ljust(1024*512,b'\0')
    if new:
        return bank(3,0o641)+bank(2,0)
    base = bank(1,0o644)
    return base+bytes(len(base))


def probe(qemu,kernel,case):
    with TemporaryDirectory(dir='build') as root:
        image = Path(root)/'private.img'
        if case in ('mode-avfs','mode-image','mode-parent'):
            mode,first = 'fs volume',FS
            if case!='mode-avfs':
                mode,first = 'tmp',image
                image.write_bytes(b'IM')
            out = guest.run(qemu,kernel,[first,PROG,apps.HELLO],'avis-run '+mode,shift=1)
            after = apps.success(apps.HELLO)
            require(out.endswith(after),repr(out))
            if first==image:
                require(image.read_bytes()==b'IM','changed package')
            return verdict(out[:-len(after)],[b''])
        extra = ['-drive',f'file={image},format=raw,if=ide']
        def boot(options,read=False):
            args = 'avis-run '+options+' disk'+(' read' if read else '')
            out = guest.run(qemu,kernel,[PROG],args,extra,shift=1)
            return verdict(out,[b''])
        if case in ('mode-group','mode-group-loss','mode-exec','matrix'):
            rows = [(f'f{i}'.encode(),i*64+((i+3)%8)*8+(i+5)%8) for i in range(8)]
            expect = ad02(rows,1)+bytes(wide.BANK)
            image.write_bytes(expect)
            for opts in ('user 1000 1000','user 2000 1000','user 2000 3000'):
                result = boot(opts,True)
                if result!='OK':
                    return result
                require(image.read_bytes()==expect,'matrix changed disk')
            return 'OK'
        fmt = case if case in ('AD02','AD03') else 'AD01'
        image.write_bytes(volume(fmt,False))
        expect = volume(fmt,True)
        for opts in ('user 1000 1000','user 2000 1000','user 2000 3000'):
            result = boot(opts)
            if result!='OK':
                return result
            require(image.read_bytes()==expect,'unexpected '+fmt+' bytes after '+opts)
        return 'OK'


if __name__=='__main__':
    signal.signal(signal.SIGALRM,apps.timeout)
    if sys.argv[1]=='probe':
        result = probe(*sys.argv[2:])
        print(result)
        sys.exit(int(result!='OK'))
    goose,qemu = sys.argv[1:]
    processes.fixture('permissions',[(1,b'data',b'A'),(5,b'run',apps.HELLO.read_bytes())])
    for label in ('AD01','AD02','AD03','matrix','mode-avfs','mode-image'):
        result = probe(qemu,'avis-kernel',label)
        require(result=='OK',label+' '+result)
        print('permissions',label,'OK',flush=True)
    variants.run(goose,qemu,__file__,CASES)
