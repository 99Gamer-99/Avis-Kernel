"""Exercise descriptor authority in Ring 3, using only private test images."""
from pathlib import Path
import re
import signal
import sys
from tempfile import TemporaryDirectory

import apps
import disk
import guest
import processes
import variants

FILE = 'src/files.goose'
DISK = 'src/disk.goose'
VM = 'src/vma.goose'
PROG = Path('build/rights')
FS = Path('build/rights.avfs')
CASES = [
    ('fd-mask',FILE,'keep > 255','keep > 256','exit 13'),
    ('fd-add',FILE,'if !permits(i,keep as i64)','if false','exit 14'),
    ('fd-dir',FILE,'if !permits(dir as i64,FD_LOOKUP)','if false','exit 16'),
    ('fd-write',DISK,' || !permits(fd,FD_WRITE)','','exit 21'),
    ('fd-resize',DISK,'if !permits(fd,FD_RESIZE)','if false','exit 22'),
    ('fd-sync',DISK,'if !permits(fd,FD_SYNC)','if false','exit 23'),
    ('fd-stat',DISK,'if !permits(fd,FD_STAT)','if false','exit 28'),
    ('fd-read',DISK,'if !permits(fd,FD_READ) { return -13; }\n        if c == 0',
     'if c == 0','exit 29'),
    ('fd-seek',FILE,'if !permits(i,FD_SEEK)','if false','exit 31'),
    ('fd-reuse',DISK,'if access != 1 { rights |= FD_READ; }','rights |= FD_READ;','exit 35'),
    ('fd-avfs-map',VM,'FD_READ | FD_MAP','FD_READ','exit 53'),
    ('fd-avfs-copy',VM,'FD_READ | FD_MAP','FD_MAP','exit 55'),
    ('fd-avfs-stat',FILE,'if !permits(i,FD_STAT)','if false','exit 56'),
    ('fd-avfs-read',FILE,' || !permits(i,FD_READ)','','exit 57'),
    ('fd-avfs-fork','src/process.goose','s[at+20] = handles[i].rights;',
     's[at+20] = handles[i].rights | 8;','exit 62'),
    ('fd-image',DISK,'if !permits(fd,FD_READ) { return -13; }\n        let at',
     'let at','exit 71'),
]


def probe(qemu,kernel,case):
    with TemporaryDirectory(dir='build') as tmp:
        drive = Path(tmp)/'private.img'
        extra = []
        if case.startswith('fd-avfs'):
            args,files = 'fs volume',[FS,PROG,apps.HELLO]
        elif case=='fd-image':
            drive.write_bytes(b'IM')
            args,files = 'tmp',[drive,PROG,apps.HELLO]
        else:
            drive.write_bytes(disk.reference())
            args,files = 'disk',[PROG,apps.HELLO]
            extra = ['-drive',f'file={drive},format=raw,if=ide']
        out = guest.run(qemu,kernel,files,'avis-run '+args,extra,shift=1)
        match = re.fullmatch(rb'APP BEGIN\n\nAPP EXIT (\d+) REAP ([1-9]\d*) OK\n'
                             +re.escape(apps.success(apps.HELLO)),out)
        apps.require(match is not None and int(match[2])>200,repr(out))
        if match[1]!=b'0':
            return 'exit '+match[1].decode()
        if args=='disk':
            apps.require(drive.read_bytes()==disk.reference(),'disk bytes changed')
        if args=='tmp':
            apps.require(drive.read_bytes()==b'IM','image changed')
        return 'OK'


if __name__=='__main__':
    signal.signal(signal.SIGALRM,apps.timeout)
    if sys.argv[1]=='probe':
        verdict = probe(*sys.argv[2:])
        print(verdict)
        sys.exit(int(verdict!='OK'))
    goose,qemu = sys.argv[1:]
    processes.fixture('rights',[(1,b'data',b'Merhaba\n'),(5,b'self',PROG.read_bytes()),(5,b'bad',b'no')])
    for case in ('fd-disk','fd-avfs','fd-image'):
        verdict = probe(qemu,'avis-kernel',case)
        apps.require(verdict=='OK',case+' '+verdict)
        print(case,'grant, drop, deny, next program and cleanup OK',flush=True)
    variants.run(goose,qemu,__file__,CASES)
