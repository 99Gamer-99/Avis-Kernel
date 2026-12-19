"""Observe per-PID limits inside the guest and the exact watchdog tick outside it."""
from pathlib import Path
import re
import signal
import sys

import apps
import guest
import processes
import variants

APP = 'src/application.goose'
SYS = 'src/syscall.goose'
PROC = 'src/process.goose'
VM = 'src/vma.goose'
PROG = Path('build/quota')
FS = Path('build/quota.avfs')
CASES = [
    ('quota-load',APP,'nframes > boot_pages','nframes > boot_pages+1','admission'),
    ('quota-upper',APP,'if value > cap','if value > cap+1','accepted'),
    ('quota-raise',SYS,'pages > page_cap as u64','pages > page_cap as u64+1','exit 11'),
    ('quota-ticks',SYS,'ticks > tick_cap','ticks > tick_cap+1','exit 12'),
    ('quota-floor',SYS,'pages < private_pages() as u64','pages+1 < private_pages() as u64','exit 13'),
    ('quota-rollback',VM,'shrink_tables(buf,states,previous);\n        return -12;\n    }\n    // Bit',
     'return -12;\n    }\n    // Bit','exit 17'),
    ('quota-tables',VM,'vm_used+2*groups','vm_used+groups','exit 18'),
    ('quota-mmap',VM,'private_pages()+needed > page_cap','private_pages()+needed > page_cap+1','exit 19'),
    ('quota-brk',SYS,'private_pages()+next-old > page_cap','private_pages()+next-old > page_cap+1','exit 22'),
    ('quota-exec',PROC,' || nframes > page_cap','','exit 0 big'),
    ('quota-inherit',PROC,'child[97] = 0;','child[97] = 2;','exit 82'),
    ('quota-expired',SYS,'ticks <= spent','ticks == spent','exit 84'),
    ('quota-signal',SYS,'procs,frame,24);','procs,frame,9);','exit 38'),
    ('quota-cpu',SYS,'spent >= tick_cap','spent > tick_cap','ticks 8'),
    ('quota-orphan',SYS,'if family && has_peer(procs) {\n                if who == 0 { root_retired',
     'if family && has_peer(procs) && who != 0 {\n                if who == 0 { root_retired','lost peer'),
]


def fixture():
    hello = apps.HELLO.read_bytes()
    _, table, _ = apps.header(hello)
    big = apps.changed(hello, (table+112+40,'Q',640*4096))
    processes.fixture('quota', [(5,b'self',PROG.read_bytes()), (5,b'big',big)])


def probe(qemu, kernel, label):
    if label in ('quota-load','exact'):
        pages = 23 if label=='quota-load' else 24
        out = guest.run(qemu,kernel,[apps.HELLO],f'avis-run quota {pages} 100',shift=1)
        expected = b'ELF REJECT 50 ENOMEM\n' if pages==23 else apps.success(apps.HELLO)
        return 'OK' if out==expected else 'admission'
    if label=='quota-upper' or label.startswith('bad '):
        args = '8303 100' if label=='quota-upper' else label[4:]
        try:
            guest.run(qemu,kernel,[apps.HELLO],'avis-run quota '+args,shift=1)
        except apps.Mismatch as err:
            if str(err)=='kernel stop 0xe605':
                return 'OK'
            raise
        return 'accepted'
    if label=='quota-cpu':
        trace = []
        hooks = ('hbreak *avis_release\ncommands\nsilent\n'
                 'printf "TICKS %llu\\n", *(long long*)&irq_ticks-*(long long*)&app_base_ticks\n'
                 'continue\nend\n')
        spin = Path('build/SPIN')
        out = guest.run(qemu,kernel,[spin],'avis-run quota 8302 7',shift=3,
                        fd=0,observe=(hooks,trace))
        apps.require(out==apps.success(spin,b'','FAULT 32 0'),repr(out))
        ticks, = re.findall(r'TICKS (\d+)',trace[0])
        return 'OK' if ticks=='7' else 'ticks '+ticks
    mode = 'family' if label in ('family','quota-inherit','quota-expired','quota-signal') else 'memory'
    if label=='quota-orphan':
        mode = 'root'
    out = guest.run(qemu,kernel,[FS,PROG,apps.HELLO],'avis-run quota 600 80 fs '+mode,shift=1)
    after = apps.success(apps.HELLO)
    apps.require(out.endswith(after),'next module '+repr(out))
    first = out[:-len(after)]
    if mode=='root':
        if first.startswith(b'APP BEGIN\n\nAPP FAULT 32 0 '):
            return 'lost peer'
        apps.require(re.fullmatch(rb'APP BEGIN\npeer\nAPP FAULT 32 0 REAP \d+ OK\n',first),repr(first))
        return 'OK'
    if label=='quota-exec' and first.startswith(b'APP BEGIN\nMerhaba\nAPP EXIT 0 '):
        return 'exit 0 big'
    match = re.fullmatch(rb'APP BEGIN\n\nAPP EXIT (\d+) REAP (\d+) OK\n',first)
    apps.require(match is not None,repr(first))
    if match[1]!=b'0':
        return 'exit '+match[1].decode()
    apps.require(int(match[2])>200,repr(first))
    return 'OK'


if __name__=='__main__':
    signal.signal(signal.SIGALRM,apps.timeout)
    if sys.argv[1]=='probe':
        result = probe(*sys.argv[2:])
        print(result)
        sys.exit(int(result!='OK'))
    goose,qemu = sys.argv[1:]
    fixture()
    for label in ('quota-load','exact','quota-upper','bad 0 1','bad 1 0','bad 24 101',
                  'bad 24 -1','bad 24 999999999999999999999','bad 12','memory','family',
                  'quota-orphan','quota-cpu'):
        result = probe(qemu,'avis-kernel',label)
        apps.require(result=='OK',label+' '+result)
        print(label,'OK, no live frames or aliases',flush=True)
    variants.run(goose,qemu,__file__,CASES)
