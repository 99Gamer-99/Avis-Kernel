"""AD01 tests. Only project images inside build/ are used as drives."""
from pathlib import Path
import signal
import struct
import subprocess as sp
import sys
import re
from tempfile import TemporaryDirectory

import apps
from apps import require
import guest
import variants
import processes

PROG = Path('build/file-write')
SRC = 'src/disk.goose'
CASES = [
    ('magic','elf32(data,0) != 0x31304441 || ',''),
    ('version','data[4] != 1 || ',''),
    ('blocks','data[5] != 8 ||',''),
    ('root','data[6] != 0 || (data[7] & 1)','(data[7] & 1)'),
    ('map','if used != (kind != 0)','if !used && kind != 0'),
    ('size','size > disk_room() || ',''),
    ('mode','elf16(data,k+6) > 511 || ',''),
    ('block','data[k+12] != i || ',''),
    ('linkcount',' || data[k+13] != 1',''),
    ('cycle','if p != 0 { return false; }',''),
    ('access','if !allowed(data,id,','if false && !allowed(data,id,'),
    ('append','if (flags & 4) != 0','if false'),
    ('replace','if disk_busy(dest) { return -16; }','if dest >= 0 { return -17; }'),
    ('flush','return ata_io(data[0],1,0,8);','return -5;')
]


def empty():
    return bytearray(struct.pack('<4s4B3H',b'AD01',1,8,0,1,493,1000,1000).ljust(4096,b'\0'))


def reference():
    data=empty()
    data[7]=5
    struct.pack_into('<3Bx5H',data,1024,1,0,4,8,420,1000,1000,258)
    data[1040:1044]=b'data'
    data[1088:1096]=b'Merhaba\n'
    return data


def after_two():
    data=reference()
    data[7]=9
    data[1536:2048]=data[1024:1536]
    data[1548]=3
    data[1024:1536]=bytes(512)
    return data


def corrupt(label):
    data=reference()
    at,value={
        'magic':(0,0),'version':(4,2),'blocks':(5,9),'root':(6,1),
        'map':(7,7),'size':(1029,2),'mode':(1031,4),'block':(1036,7),
        'linkcount':(1037,3),'cycle':(7,7),'kind':(1024,4),
        'width':(1026,49),'parent':(1025,8),'slash':(1040,47),
        'access':(1031,0)
    }[label]
    data[at]=value
    if label=='cycle':
        struct.pack_into('<3Bx5H',data,512,2,1,1,0,493,1000,1000,257)
        data[528]=ord('d')
    return data


def output(payload,code):
    return b'APP BEGIN\n'+payload+b'\nAPP EXIT %d REAP 248 OK\n'%code


def boot(qemu,kernel,path,read,fd=None):
    return guest.run(qemu,kernel,[PROG,PROG],'avis-run disk'+(' read' if read else ''),
                     ['-drive',f'file={path},format=raw,if=ide'],shift=2,fd=fd)


def probe(qemu,kernel,path,label):
    if label in ('append','flush','replace'):
        path.write_bytes(empty())
        disk=boot(qemu,kernel,path,False)
        print(repr(disk),file=sys.stderr)
        return disk==output(b'Merhaba\n',0)*2 and path.read_bytes()==after_two()
    data=corrupt(label)
    path.write_bytes(data)
    err=13 if label=='access' else 5
    observed=boot(qemu,kernel,path,True,2 if kernel=='avis-kernel' else None)
    return observed==output(b'hata=%d\n'%err,1)*2 and path.read_bytes()==data


CONTRACT=[
    ('truncate',SRC,'if (flags & 512) != 0 {','if false {','disk 24'),
    ('parent-step','src/files.goose','current = nodes[current].parent;','current = current+0;','disk 26'),
    ('link-budget','src/files.goose','if links > 40 { return -40; }','if links > 40 { return -2; }','disk 14'),
    ('shrink-zero',SRC,'data[nodes[id].offset+first+j] = 0;','data[nodes[id].offset+first+j] = 1;','disk 28'),
    ('unlink-zero',SRC,'for j in BLOCK { data[k+j] = 0; }','data[k] = 0;','disk 15'),
    ('mask',SRC,'mode & 511 & ~creation_mask','mode & 511','disk 4'),
    ('uid','src/syscall.goose','number == 108 { result = task_gid; }',
     'number == 108 { result = task_gid+1; }','disk 4'),
    ('EFBIG',SRC,'if b > disk_room() as u64 { return -27; }','if b > disk_room() as u64 { return -22; }','disk 17'),
    ('ENOSPC',SRC,'if id == disk_count() { return -28; }','if id == disk_count() { return -5; }','disk 19'),
    ('O_EXCL',SRC,'if (flags & 192) == 192 { return -17; }',
     'if (flags & 192) == 192 { return -22; }','disk 6')
]


def rsp_failure(kernel):
    top=apps.read_symbols(kernel)['stack_top']
    return f'kernel RSP {top-8:#x}, expected {top:#x}'


def return_cases():
    path='arch/x86_64/boot.S'
    call='    call kernel_entry'
    return [
        ('return-rax',path,call,call+'\n    xor $1, %eax','kernel stop 0x41564952'),
        ('return-rsp',path,call,call+'\n    sub $8, %rsp',rsp_failure)
    ]


def space(qemu,kernel):
    with TemporaryDirectory(dir='build') as tmp:
        path=Path(tmp)/'space.img'
        path.write_bytes(empty())
        out=guest.run(qemu,kernel,['build/disk-contract']*2,'avis-run disk',
                      ['-drive',f'file={path},format=raw,if=ide'],shift=2)
        if out==b'APP BEGIN\n\nAPP EXIT 0 REAP 249 OK\n'*2 and path.read_bytes()==empty():
            return 'OK'
        hit=re.match(rb'APP BEGIN\n\nAPP EXIT ([1-9]\d*) REAP 249 OK\n',out)
        require(hit is not None,repr(out))
        return 'disk '+hit[1].decode()


def shared(qemu,kernel):
    with TemporaryDirectory(dir='build') as tmp:
        path=Path(tmp)/'shared.img'
        path.write_bytes(reference())
        status=processes.mapped(qemu,kernel,path)
        if status=='OK':
            require(path.read_bytes()==reference(),'shared inode changed')
        return status


def test(goose,qemu):
    with TemporaryDirectory(dir='build') as tmp:
        image=Path(tmp)/'disk.img'
        for label in [x[0] for x in CASES[:-3]]+['kind','width','parent','slash']:
            require(probe(qemu,'avis-kernel',image,label),label)
            print(label,'expected and observed',13 if label=='access' else 5,'x2, unchanged',flush=True)
        # POSIX class selection is exclusive, even if a lower class grants read.
        for uid,gid,mode,allow in [(1000,1000,0o400,True),(1000,1000,0o044,False),
                                   (1001,1000,0o040,True),(1001,1000,0o004,False),
                                   (1001,1001,0o004,True),(1001,1001,0o440,False)]:
            data=reference()
            struct.pack_into('<HHH',data,1024+6,mode,uid,gid)
            image.write_bytes(data)
            observed=boot(qemu,'avis-kernel',image,True,1 if allow else 2)
            expected=output(b'Merhaba\n',0) if allow else output(b'hata=13\n',1)
            require(observed==expected*2 and data==image.read_bytes(),repr((mode,uid,gid,observed)))
            print('read permission',uid,gid,oct(mode),allow,'x2 unchanged',flush=True)
    image=Path('build/disk.img')
    require(not image.is_symlink() and (not image.exists() or
            (image.stat().st_nlink==1 and image.read_bytes() in (empty(),reference(),after_two()))),
            'refuse to replace an unrelated image')
    image.write_bytes(empty())
    with TemporaryDirectory(dir='build') as tmp:
        for read in [False,True]:
            expected=b''
            for _ in range(2):
                run=sp.run([PROG,tmp]+(['read'] if read else []),capture_output=True,timeout=3)
                expected+=output(run.stdout+run.stderr,run.returncode)
                print('read' if read else 'create',run.stdout,run.stderr,run.returncode)
            observed=boot(qemu,'avis-kernel',image,read,1)
            require(expected==observed and image.read_bytes()==after_two(),repr(observed))
            print('AD01',observed,'disk bytes OK')
    with TemporaryDirectory(dir='build') as tmp:
        for _ in range(2):
            p=sp.run(['build/disk-contract',tmp,'linux'],capture_output=True,timeout=5)
            require((p.stdout,p.stderr,p.returncode)==(b'',b'',0),'disk-contract native')
    require(space(qemu,'avis-kernel')=='OK','disk-contract')
    print('umask/uid/gid/errors x2, guest EFBIG/ENOSPC, delete/reuse, all 4096 bytes restored',flush=True)
    processes.native_map(disk=True)
    require(shared(qemu,'avis-kernel')=='OK','shared AD01')
    print('AD01 fork, shared cursor, reopen, guest EBUSY x2')
    variants.run(goose,qemu,__file__,[('held',SRC,'if (disk_held & (1 << id)) != 0 { return true; }','','mapped 37')]+CONTRACT+return_cases()+[(label,SRC,a,b,'mismatch '+label) for label,a,b in CASES])


if __name__=='__main__':
    signal.signal(signal.SIGALRM,apps.timeout)
    if sys.argv[1]=='probe' and sys.argv[4]=='held':
        verdict=shared(*sys.argv[2:4])
        print(verdict)
        sys.exit(int(verdict!='OK'))
    if sys.argv[1]=='probe' and sys.argv[4] in {row[0] for row in CONTRACT+return_cases()}:
        try:
            verdict=space(*sys.argv[2:4])
        except apps.Mismatch as error:
            if sys.argv[4] not in ('return-rax','return-rsp'):
                raise
            verdict=str(error)
        print(verdict)
        sys.exit(int(verdict!='OK'))
    if sys.argv[1]=='probe':
        with TemporaryDirectory(dir='build') as tmp:
            passed=probe(sys.argv[2],sys.argv[3],Path(tmp)/'disk.img',sys.argv[4])
        print('OK' if passed else 'mismatch '+sys.argv[4])
        sys.exit(int(not passed))
    test(*sys.argv[1:])
