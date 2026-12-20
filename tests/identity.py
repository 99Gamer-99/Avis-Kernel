"""Exercise non-root credentials across launches, fork, exec and real AD01 remounts."""
from pathlib import Path
import re
import signal
import struct
import sys
from tempfile import TemporaryDirectory

import apps
from apps import require
import disk
import guest
import processes
import variants

PROG = Path('build/identity')
FS = Path('build/identity.avfs')
A = 'src/application.goose'
D = 'src/disk.goose'
P = 'src/process.goose'
S = 'src/syscall.goose'
CASES = [
    ('id-zero',A,'if id == 0 { return -1; }','if false { return -1; }','accepted'),
    ('id-max',A,'if id > 65534','if id > 65535','accepted'),
    ('id-extra',A,'if users == 2 && module_total','if false && module_total','accepted'),
    ('id-sys',S,'number == 107 { result = task_uid; }','number == 107 { result = task_gid; }','exit 11'),
    ('id-aux',A,'if i < 2 { task_uid }','if i < 3 { task_uid }','exit 12'),
    ('id-setuid',S,'if a == task_uid as u64','if true','exit 14'),
    ('id-setgid',S,'if a == task_gid as u64','if true','exit 15'),
    ('id-high',S,'if a == task_uid as u64','if (a & 65535) == task_uid as u64','exit 18'),
    ('id-fork',P,'child[97] = 0;','child[97] = 0; child[98] = 0;','exit 26'),
    ('id-exec',P,'    construct(file,buf,next,launch,seeds);',
     '    task_gid = 1000; construct(file,buf,next,launch,seeds);','exit 26'),
    ('id-owner',D,'elf16(data,k+2) == task_uid','elf16(data,k+2) == 1000','exit 31'),
    ('id-group',D,'elf16(data,k+4) == task_gid','elf16(data,k+4) == 1000','exit 39'),
    ('id-store',D,'short_store(data,k+8,task_uid);','short_store(data,k+8,1000);','exit 34'),
    ('id-tmp',D,'short_store(data,BLOCK+10,task_gid);','short_store(data,BLOCK+10,1000);','exit 44'),
]
BAD = {'id-zero':'0 2', 'id-max':'1 65535', 'id-extra':'1 2 user 3 4'}


def verdict(out, expected):
    records = list(re.finditer(rb'APP BEGIN\n([^\n]*)\nAPP EXIT (\d+) REAP ([1-9]\d*) OK\n',out))
    require(len(records)==len(expected) and b''.join(m[0] for m in records)==out, repr(out))
    for m in records:
        require(int(m[3])>200,repr(out))
        if m[2]!=b'0':
            return 'exit '+m[2].decode()
    require([m[1] for m in records]==expected,repr(out))
    return 'OK'


def volume(qemu,kernel):
    data = disk.empty()
    data[7] = 3
    struct.pack_into('<3Bx5H2x48s',data,512,2,0,3,0,0o750,2001,3002,257,b'box')
    with TemporaryDirectory(dir='build') as root:
        image = Path(root)/'identity.img'
        image.write_bytes(data)
        drive = ['-drive',f'file={image},format=raw,if=ide']
        out = guest.run(qemu,kernel,[PROG,PROG],'avis-run user 2001 3002 user 2002 3002 disk',drive,shift=1)
        result = verdict(out,[b'owner',b'group'])
        if result!='OK':
            return result
        data[7] = 7
        struct.pack_into('<3Bx5H2x48s',data,1024,1,1,4,1,0o640,2001,3002,258,b'mine')
        data[1088] = ord('A')
        require(image.read_bytes()==data,'wrong ownership, mode or contents')
        out = guest.run(qemu,kernel,[PROG],'avis-run user 2003 3003 disk',drive,shift=1)
        result = verdict(out,[b'other'])
        require(image.read_bytes()==data,'foreign user changed disk')
        return result


def probe(qemu,kernel,label):
    if label in BAD or label.startswith('bad '):
        args = BAD.get(label,label[4:])
        try:
            guest.run(qemu,kernel,[apps.HELLO],'avis-run user '+args,shift=1)
        except apps.Mismatch as err:
            if str(err)=='kernel stop 0xe605':
                return 'OK'
            raise
        return 'accepted'
    if label in ('disk','id-group','id-owner','id-store'):
        return volume(qemu,kernel)
    if label=='first':
        return verdict(guest.run(qemu,kernel,[PROG,PROG],'avis-run user 1 65534',shift=1),[b'',b''])
    if label=='last':
        return verdict(guest.run(qemu,kernel,[PROG],'avis-run user 65534 1 42',shift=1),[b''])
    with TemporaryDirectory(dir='build') as root:
        cmd = 'avis-run quota 600 90 user 2001 3002 '
        if label=='id-tmp':
            volume_file = Path(root)/'package'
            volume_file.write_bytes(b'IM')
            cmd += 'tmp'
        else:
            volume_file = FS
            cmd += 'fs fork'
        out = guest.run(qemu,kernel,[volume_file,PROG,apps.HELLO],cmd,shift=1)
        tail = apps.success(apps.HELLO)
        require(out.endswith(tail),repr(out))
        return verdict(out[:-len(tail)],[b''])


if __name__=='__main__':
    signal.signal(signal.SIGALRM,apps.timeout)
    if sys.argv[1]=='probe':
        result = probe(*sys.argv[2:])
        print(result)
        sys.exit(int(result!='OK'))
    goose,qemu = sys.argv[1:]
    processes.fixture('identity',[(5,b'self',PROG.read_bytes()),(5,b'bad',b'no')])
    for case in ('first','last','family','id-tmp','disk',*BAD,'bad 1 0','bad 65535 2',
                 'bad 2 -1','bad 18446744073709551617 3','bad 4','bad 3 4x',
                 'bad 5 6 user 7 8 user 9 10'):
        result = probe(qemu,'avis-kernel',case)
        require(result=='OK',case+' '+result)
        print('identity',case,'OK',flush=True)
    variants.run(goose,qemu,__file__,CASES)
