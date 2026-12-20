"""Verify directory boundaries with distinct inside and outside content."""
from pathlib import Path
import signal
import struct
import sys
from tempfile import TemporaryDirectory

import apps
from apps import require
import disk
import guest
from identity import verdict
import variants

PROG = Path('build/paths')
FS = Path('build/paths.avfs')
F,D = 'src/files.goose','src/disk.goose'
CASES = [
    ('path-parent',F,'if current == anchor {','if false {','exit 7'),
    ('path-absolute',F,"if beneath && pathbuf[0] == '/'","if false","exit 8"),
    ('path-jump',F,'if beneath { return -18; }\n            current = if rooted',
     'current = if rooted','exit 10'),
    ('path-direct',F,'(policy & NO_SYMLINKS) != 0 || ','','exit 11'),
    ('path-tail',F,'pos == end && (policy & NOFOLLOW)','(policy & NOFOLLOW)','exit 6'),
    ('path-follow',D,'policy |= flags & NOFOLLOW;','','exit 13'),
    ('path-root',F,"pathbuf[0] != '/' || rooted","pathbuf[0] != '/'",'exit 15'),
    ('path-clamp',F,'if rooted { continue; }','','exit 16'),
    ('path-rebase',F,'current = if rooted { anchor } else { 0 };','current = 0;','exit 17'),
    ('path-size',D,'if d < 24 { return -22; }','if d < 23 { return -22; }','exit 31'),
    ('path-extra',D,'if d > 24 { return -7; }','if d > 25 { return -7; }','exit 32'),
    ('path-conflict',D,' || (policy & 24) == 24','','exit 36'),
    ('path-unknown',D,'(policy & ~28) != 0 || ','','exit 37'),
    ('path-mode',D,' || (mode != 0 && (flags & 64) == 0)','','exit 39'),
    ('path-create',D,'let parent = walk_path(data,dir,at,policy);',
     'let parent = walk_path(data,dir,at,policy & ~IN_ROOT);','exit 67'),
]
NODES = [(0,2,b'box',b''),(0,1,b'key',b'O'),(1,1,b'key',b'I'),(1,3,b'up',b'../key'),
         (1,3,b'abs',b'/key'),(1,3,b'local',b'key'),(1,3,b'dir',b'.')]


def avfs():
    data = struct.pack('<4sII',b'AVFS',1,len(NODES))
    for parent,kind,name,body in NODES:
        data += struct.pack('<4I64s',parent,kind,len(name),len(body),name)
    FS.write_bytes(data+b''.join(row[3] for row in NODES))


def drive(create,new=False):
    data = disk.empty()
    entries = NODES[:-1] if create else NODES
    if new:
        entries = entries+[(1,1,b'fresh',b'F')]
    data[7] = (2<<len(entries))-1
    for i,(parent,kind,name,body) in enumerate(entries,1):
        mode = 0o600 if name==b'fresh' else (0o644 if kind==1 else 0o755)
        struct.pack_into('<3Bx5H2x48s',data,512*i,kind,parent,len(name),len(body),mode,1000,1000,256+i,name)
        data[512*i+64:512*i+64+len(body)] = body
    return data


def probe(qemu,kernel,label):
    with TemporaryDirectory(dir='build') as tmp:
        image = Path(tmp)/'paths.img'
        files = [PROG,apps.HELLO]
        extra = []
        create = label=='path-create'
        if create or label=='disk':
            image.write_bytes(drive(create))
            args = 'disk read' if create else 'disk'
            extra = ['-drive',f'file={image},format=raw,if=ide']
        else:
            args = 'fs box'
            files.insert(0,FS)
        out = guest.run(qemu,kernel,files,'avis-run '+args,extra,shift=1)
        after = apps.success(apps.HELLO)
        require(out.endswith(after),repr(out))
        result = verdict(out[:-len(after)],[b''])
        if result=='OK' and extra:
            require(image.read_bytes()==drive(create,create),'unexpected AD01 modification')
        return result


if __name__=='__main__':
    signal.signal(signal.SIGALRM,apps.timeout)
    if sys.argv[1]=='probe':
        result = probe(*sys.argv[2:])
        print(result)
        sys.exit(int(result!='OK'))
    goose,qemu = sys.argv[1:]
    avfs()
    for label in ('avfs','disk','path-create'):
        result = probe(qemu,'avis-kernel',label)
        require(result=='OK',label+' '+result)
        print('paths',label,'OK',flush=True)
    variants.run(goose,qemu,__file__,CASES)
