"""Untrusted media. No drive is host-enforced read-only: verify all bytes."""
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
from permissions import ad02
import processes
import variants
import wide

APP = Path('build/media')
FS = Path('build/media.avfs')
A,D,V = 'src/application.goose','src/disk.goose','src/vma.goose'
LIMIT = 2*(33+32768)
CASES = [
    ('media-scope',A,'dyn_boot || ram_boot || (!fs_boot && !disk_boot)','dyn_boot || ram_boot','accepted'),
    ('media-loader',A,'if media_only { return 47; }','','missing loader'),
    ('media-open',D,'(flags & 0x643)','(flags & 0x642)','exit 17'),
    ('media-create',D,'(flags & 0x643)','(flags & 0x603)','exit 21'),
    ('media-append',D,'(flags & 0x643)','(flags & 0x243)','exit 20'),
    ('media-access',D,'((bits & 1) != 0 && nodes[id].kind != 2)','false','exit 12'),
    ('media-write',D,'if (bits & 2) != 0 || ((','if ((','exit 13'),
    ('media-mode',D,'if !query { return -30; }\n        if (bits & 2)','if (bits & 2)','exit 15'),
    ('media-exec','src/process.goose','if media_only { return -13; }','','exit 23'),
    ('media-fd',D,'op != 75 && op != 267','op != 75 && op != 1 && op != 267','exit 24'),
    ('media-mkdir',D,'op != 75 && op != 267','op != 75 && op != 258 && op != 267','exit 26'),
    ('media-map',V,'if media_only && (prot & 4) != 0','if false','exit 32'),
    ('media-protect',V,'if media_only && !remove && (prot & 4) != 0','if false','exit 35'),
    ('media-bitmap',D,'elf64(data,16) >> 33','elf64(data,16) >> 41','exit 40'),
    ('media-format',D,'if !media_only && !packed && (elf32(data,0)','if !packed && (elf32(data,0)','exit 40'),
    ('media-cap',D,'capacity > 2*(DIRECTORY+MAX_FILE/BLOCK)','capacity > 2*(DIRECTORY+MAX_FILE/BLOCK)+1','exit 40'),
]
BAD = {'media-scope':'','media-tmp':' tmp','media-dyn':' dyn','media-net':' net 1234',
       'media-arg':'x disk','media-twice':' media disk'}


def image(case):
    legacy = disk.reference()
    struct.pack_into('<H',legacy,1030,0o755)
    if case=='media-format':
        return legacy.ljust(2*wide.BANK,b'\0'), True
    if case in ('ninth','short'):
        return legacy.ljust(9*512,b'\0') if case=='ninth' else legacy[:7*512], True
    if case=='cycle':
        return disk.corrupt('cycle'), True
    if case in ('AD02','media-bitmap'):
        buf = ad02([(b'data',0o755)],1)
        if case=='media-bitmap':
            buf[21]=1
        return wide.seal(buf)+bytes(wide.BANK), case!='AD02'
    if case in ('AD03','media-cap','max','bad-crc','recovery','bad-parent','bad-extent','high-map'):
        count = LIMIT if case in ('media-cap','max') else 2048
        buf = ad03.snapshot(count//2,{'data':b'Merhaba\n'},3)
        if case=='bad-parent':
            buf[513]=1
        if case=='bad-extent':
            struct.pack_into('<Q',buf,512+72,32)
        if case=='high-map':
            buf[23]=128
        if case in ('bad-crc','recovery'):
            buf[ad03.META]^=1
        if case=='recovery':
            second=ad03.snapshot(count//2,{'data':b'Merhaba\n'},2)
            buf=buf.ljust(count*256,b'\0')+second
        else:
            ad03.seal(buf)
        return buf.ljust((count+(case=='media-cap'))*512,b'\0'),case not in ('AD03','max','recovery')
    return legacy,False


def probe(qemu,kernel,case):
    if case in BAD:
        try:
            guest.run(qemu,kernel,[apps.HELLO],'avis-run media'+BAD[case],shift=1)
        except apps.Mismatch as error:
            if str(error)=='kernel stop 0xe605':
                return 'OK'
            raise
        return 'accepted'
    after = apps.success(apps.HELLO)
    with TemporaryDirectory(dir='build') as tmp:
        p = Path(tmp)/'source.img'
        if case in ('AVFS','media-loader','bad-avfs','media-map','media-protect','media-exec'):
            files = [FS,APP,apps.HELLO]
            if case=='bad-avfs':
                p.write_bytes(FS.read_bytes()+b'!')
                files[0]=p
            if case=='media-loader':
                files[1]=Path('build/hello-dyn')
            out=guest.run(qemu,kernel,files,'avis-run media fs data',shift=1)
            if case=='bad-avfs':
                require(out==b'AVFS REJECT\n',repr(out))
                return 'OK'
            if case=='media-loader':
                if out==b'ELF REJECT 46 ENOENT\n'+after:
                    return 'missing loader'
                require(out==b'ELF REJECT 47 EACCES\n'+after,repr(out))
                return 'OK'
        else:
            data,invalid = image(case)
            p.write_bytes(data)
            opts = 'avis-run media disk'+(' read' if invalid else '')
            out=guest.run(qemu,kernel,[APP,apps.HELLO],opts,
                          ['-drive',f'file={p},format=raw,if=ide'],shift=1)
        require(out.endswith(after),repr(out))
        result = verdict(out[:-len(after)],[b''])
        if result=='OK' and p.exists():
            require(p.read_bytes()==data,'drive changed: '+case)
        return result


if __name__=='__main__':
    signal.signal(signal.SIGALRM,apps.timeout)
    if sys.argv[1]=='probe':
        result=probe(*sys.argv[2:])
        print(result)
        sys.exit(int(result!='OK'))
    goose,qemu=sys.argv[1:]
    processes.fixture('media',[(5,b'data',b'Merhaba\n')])
    for case in ('AD01','AD02','AD03','AVFS','media-loader','bad-avfs','short','ninth','cycle',
                 'media-format','media-bitmap','high-map','bad-crc','bad-parent','bad-extent',
                 'recovery','max','media-cap',*BAD):
        result=probe(qemu,'avis-kernel',case)
        require(result=='OK',case+' '+result)
        print('media',case,'OK',flush=True)
    variants.run(goose,qemu,__file__,CASES)
