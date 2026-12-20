"""VM contract, field-level mutations, page accounting and post-fault continuation."""
from pathlib import Path
import re
import signal
import subprocess as sp
import sys

import apps
from apps import require
import fileio
import guest
import variants

VM = 'src/vma.goose'
ASM = 'arch/x86_64/application.S'
CASES = [
    ('first-fit',VM,'first = i+1-pages;', 'first = i+2-pages;', 'step 37'),
    ('length',VM,'size == 0 || offset%PAGE','false || offset%PAGE','step 1'),
    ('fd',VM,'handles[fd as i64].node == 0 { return -9;', 'handles[fd as i64].node == 0 { return -22;','step 2'),
    ('align',VM,'offset%PAGE != 0','false','step 3'),
    ('fixed-align',VM,'if va%PAGE != 0 { return -22; }','if false { return -22; }','step 4'),
    ('exist',VM,'return -17;', 'return -12;', 'step 6'),
    ('copy',VM,'if (rec & 7) == 0 ||','if false ||','step 10'),
    ('map-WX',VM,'if prot > 7 || (prot & 6) == 6','if prot > 7','step 15'),
    ('fixed-start',VM,'if va < VM_BASE as u64 || va > (VM_BASE+vm_bytes()-pages*PAGE) as u64 { return -1;',
     'if va < VM_BASE as u64 || va > (VM_BASE+vm_bytes()-pages*PAGE) as u64 { return -12;','step 16'),
    ('budget',VM,'if size > (vm_bytes() as u64) || pts[VM_DIR] != 0 { return -12;', 'if size > (vm_bytes() as u64) || pts[VM_DIR] != 0 { return -22;','step 17'),
    ('private',VM,'(flags & ~0x100032) != 0 || (flags & 2) == 0','false','step 18'),
    ('protect-WX',VM,'!remove && (prot > 7 || (prot & 6) == 6)','!remove && prot > 7','step 21'),
    ('clear',VM,'vm_wipe(buf,at);\n        let read','if slot != 0 { vm_wipe(buf,at); }\n        let read','step 25'),
    ('VMA',VM,'if run != pages { return -12; }','if run != pages { return -22; }','step 27'),
    ('EOF-map',VM,'if offset >= file.size as u64 { return -22; }','if offset >= file.size as u64 { return -9; }','step 28'),
    ('TLB',ASM,'mov app_root(%rip), %rax\n    mov %rax, %cr3','mov app_root(%rip), %rax\n    nop','no CR3')
]


def probe(qemu,kernel):
    code = sp.check_output(['objdump','-d','--disassemble=app_run',kernel],text=True)
    if not re.search(r'mov\s+%rax,%cr3',code.split('<app_resume>:\n')[-1]):
        return 'no CR3'
    prog = 'build/mmap-contract'
    out = guest.run(qemu,kernel,[fileio.IMAGE,prog,prog],'avis-run fs line')
    codes = re.findall(rb'APP EXIT (\d+) REAP \d+ OK',out)
    require(len(codes)==2 and codes[0]==codes[1],repr(out))
    if codes[0]!=b'0':
        return 'step '+codes[0].decode()
    require(re.fullmatch(rb'(APP BEGIN\n\nAPP EXIT 0 REAP [1-9]\d* OK\n){2}',out),repr(out))
    return 'OK'


if __name__=='__main__':
    signal.signal(signal.SIGALRM,apps.timeout)
    if sys.argv[1]=='probe':
        answer = probe(*sys.argv[2:4])
        print(answer)
        sys.exit(int(answer!='OK'))
    goose,qemu = sys.argv[1:]
    kernel = 'avis-kernel'
    fileio.fixture()
    for arg in ['line','empty','binary','unknown']:
        expected = (fileio.FILES[arg],b'',0) if arg!='unknown' else (b'',b'hata=2\n',1)
        fileio.compare(qemu,kernel,Path('build/mmap-file'),arg,expected)
    for exe,expected in [('mmap-test',b'OK\n'),('mmap-contract',b'')]:
        p = Path('build')/exe
        for _ in range(2):
            require(fileio.native(p)==(expected,b'',0),exe+' Linux')
        if exe=='mmap-test':
            for ram in (128,8192):
                out = guest.run(qemu,kernel,[p,p],'avis-run',fd=1,shift=0,ram=ram)
                require(out==b'APP BEGIN\nOK\n\nAPP EXIT 0 REAP 248 OK\n'*2,repr(out))
                print(f'{ram} MiB: 16 MiB read/write twice, no live frames',flush=True)
        else:
            require(probe(qemu,kernel)=='OK','mmap-contract')
        print(exe,'16 MiB + 1000 loops' if exe=='mmap-test' else 'first fit', 'Linux = Avis x2',expected,'exit 0, live frames at idle = 0',flush=True)
    out=guest.run(qemu,kernel,['build/mmap-fault',apps.HELLO],'avis-run')
    require(re.fullmatch(rb'APP BEGIN\n\nAPP FAULT 14 4 REAP \d+ OK\n'+re.escape(apps.success(apps.HELLO)),out),repr(out))
    print('PROT_NONE -> #PF 14/4, next OK',flush=True)
    variants.run(goose,qemu,__file__,CASES)
