"""Resource admission, failure atomicity and reuse in a real process family."""
from pathlib import Path
import re
import signal
import sys
from tempfile import TemporaryDirectory

import apps
from permissions import volume
import guest
import processes
import variants

APP, PROC, SYS = 'src/application.goose','src/process.goose','src/syscall.goose'
PROG, FS = Path('build/resources'), Path('build/resources.avfs')
CASES = [
    ('pool-load',APP,'nframes > pool_pages','nframes > pool_pages+1','admission'),
    ('pool-max',APP,'if value > max {','if value > max+1 {','accepted'),
    ('pool-low',APP,'j == 2 && value < 3','j == 2 && value < 2','accepted'),
    ('pool-pid',PROC,'id >= pool_tasks || 2*private_pages()',
     'id > pool_tasks || 2*private_pages()','exit 29'),
    ('pool-fork',PROC,'2*private_pages() > available_pages(p)','2*private_pages() > available_pages(p)+2','exit 33'),
    ('pool-saved',PROC,'+elf64(p,at+104)+2*elf64(p,at+88)','+elf64(p,at+104)+elf64(p,at+88)','exit 36'),
    ('pool-brk',SYS,'private_pages()+next-old > available','private_pages()+next-old > available+1','exit 37'),
    ('pool-mmap','src/vma.goose','private_pages()+needed > available','private_pages()+needed > available+1','exit 36'),
    ('pool-exec',PROC,'nframes > headroom','nframes > headroom+1','replaced'),
    ('pool-hard',SYS,'put64(limits, 8, amount as u64)','put64(limits, 8, amount as u64+1)','exit 10'),
    ('pool-avfs','src/files.goose','i < fd_ceiling','i <= fd_ceiling','exit 13'),
    ('pool-socket','src/localnet.goose','i < fd_ceiling','i <= fd_ceiling','exit 19'),
    ('pool-disk','src/disk.goose','if fd == fd_ceiling','if fd > fd_ceiling','exit 13'),
    ('pool-image','src/disk.goose','if fd == fd_ceiling','if fd > fd_ceiling','exit 13'),
]
INVALID = ['0 2 4','1 0 4','1 17 4','1 2 33','1 2 0','24 1','-1 1 3','3 2 4z',
           '2  3 4','1 2 3 pool 4 5 6','999999999999999999999999999 1 3']


def probe(qemu,kernel,label):
    hello = apps.success(apps.HELLO)
    if label in ('pool-load','exact','upper'):
        spec = {'pool-load':'23 1 3','exact':'24 1 3','upper':'136958 16 32'}[label]
        out = guest.run(qemu,kernel,[apps.HELLO],'avis-run pool '+spec,shift=1)
        expected = b'ELF REJECT 50 ENOMEM\n' if label=='pool-load' else hello
        return 'OK' if out==expected else 'admission'
    if label.startswith('bad ') or label in ('pool-max','pool-low'):
        spec = {'pool-max':'136959 16 32','pool-low':'24 1 2'}.get(label,label[4:])
        try:
            guest.run(qemu,kernel,[apps.HELLO],'avis-run pool '+spec,shift=1)
        except apps.Mismatch as err:
            if str(err)=='kernel stop 0xe605':
                return 'OK'
            raise
        return 'accepted'
    with TemporaryDirectory(dir='build') as tmp:
        extra = []
        files = [FS,PROG,apps.HELLO]
        spec = '2000 2 4 fs files'
        drive = Path(tmp)/'disk.img'
        if label in ('pool-disk','AD02','AD03'):
            spec = '2000 2 4 disk'
            original = volume('AD01' if label=='pool-disk' else label,False)
            drive.write_bytes(original)
            files = [PROG,apps.HELLO]
            extra = ['-drive',f'file={drive},format=raw,if=ide']
        elif label=='pool-image':
            spec = '2000 2 4 tmp'
            original = b'IM'
            drive.write_bytes(original)
            files = [drive,PROG,apps.HELLO]
        elif label in ('pool-fork','pool-saved','pool-brk','pool-mmap'):
            spec = '700 4 4 user 1000 1000 fs memory'
        elif label=='pool-exec':
            spec = '399 1 3 fs x'
        elif label=='exec-exact':
            spec = '400 1 3 fs y'
        elif label=='minimum':
            spec = '600 1 3 fs zero'
        out = guest.run(qemu,kernel,files,'avis-run quota 800 90 pool '+spec,extra,shift=1)
        if label=='exec-exact':
            return 'OK' if out==hello*2 else 'no replacement '+repr(out)
        if out==hello*2:
            return 'replaced'
        match = re.fullmatch(rb'APP BEGIN\n\nAPP EXIT (\d+) REAP ([1-9]\d*) OK\n'+re.escape(hello),out)
        apps.require(match is not None and int(match[2])>200,repr(out))
        if match[1]!=b'0':
            return 'exit '+match[1].decode()
        if extra or label=='pool-image':
            apps.require(drive.read_bytes()==original,'changed volume')
        return 'OK'


if __name__=='__main__':
    signal.signal(signal.SIGALRM,apps.timeout)
    if sys.argv[1]=='probe':
        result = probe(*sys.argv[2:])
        print(result)
        sys.exit(int(result!='OK'))
    goose,qemu = sys.argv[1:]
    processes.fixture('resources',[(1,b'data',b'Merhaba\n'),(5,b'tiny',apps.HELLO.read_bytes()),
                                  (5,b'self',PROG.read_bytes())])
    for case in ['pool-load','exact','upper','pool-max','pool-low',*('bad '+v for v in INVALID),
                 'pool-avfs','minimum','pool-disk','AD02','AD03','pool-image','pool-fork','pool-exec','exec-exact']:
        result = probe(qemu,'avis-kernel',case)
        apps.require(result=='OK',case+' '+result)
        print('resources',case,'OK',flush=True)
    variants.run(goose,qemu,__file__,CASES)
