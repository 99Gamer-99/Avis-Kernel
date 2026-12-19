"""Read VGA memory via QMP pmemsave. Never infer the screen from COM1."""
import iso as cd
import re
import signal
import subprocess as sp
import sys
import time
from pathlib import Path

import apps
import boot
import guest
import variants
from apps import require

# Check the actual controller commands in the linked image. Never run a
# modified sector count against an image, even a disposable one.
ATA='arch/x86_64/ata.S'
PS2='arch/x86_64/serial.S'
STATIC=[
    ('lba-end',ATA,'cmp ata_limit(%rip),%rax','dec %rax\n    cmp ata_limit(%rip),%rax','ATA transfer'),
    ('nIEN',ATA,'mov %rdi,%rsi\n    mov $0x3f6,%dx\n    mov $2,%al','mov %rdi,%rsi\n    mov $0x3f6,%dx\n    mov $0,%al','ATA IRQ'),
    ('sector-count',ATA,'mov %r9b,%al','mov $7,%al','ATA sectors'),
    ('data-count',ATA,'mov %rcx,%r9','mov $7,%r9d','ATA transfer'),
    ('lba-start',ATA,'cmp ata_limit(%rip),%rdx','cmp $0xfffffff,%rdx','ATA transfer'),
    ('identify-sector',ATA,'cmp $0x5000,%eax','cmp $0x4000,%eax','ATA identify'),
    ('identify-min',ATA,'cmp $8,%eax','cmp $7,%eax','ATA identify'),
    ('identify-max',ATA,'cmp $0x0fffffff,%eax','cmp $0x10000000,%eax','ATA identify'),
    ('identify-lba',ATA,'testw $0x200,98(%r8)','testw $0x100,98(%r8)','ATA identify'),
    ('i8042',PS2,'mov $20000,%ecx','mov $1,%ecx','i8042 timeout')
]


def limits(kernel):
    def asm(symbol):
        body=sp.check_output(['objdump','-d','--no-show-raw-insn','--disassemble='+symbol,kernel],text=True)
        return ' '.join(' '.join(line.split(':',1)[1].split()) for line in body.splitlines()
                        if '\t' in line and ':' in line)
    ata=asm('ata_io')
    if 'mov $0x3f6,%dx mov $0x2,%al out %al,(%dx)' not in ata:
        return 'ATA IRQ'
    if 'mov $0x1f2,%dx mov %r9b,%al out %al,(%dx) mov %r10d,%eax' not in ata:
        return 'ATA sectors'
    # Check both start and exclusive end against the same IDENTIFY result.
    bound = r'cmp 0x[0-9a-f]+\(%rip\),%{} # [0-9a-f]+ <ata_limit> ja '
    if not re.search(bound.format('rdx'),ata) or not re.search(
            r'lea \(%rdx,%rcx,1\),%rax '+bound.format('rax'),ata):
        return 'ATA transfer'
    if 'mov %rcx,%r9' not in ata or 'cmp $0xff,%rcx' not in ata:
        return 'ATA transfer'
    identify=asm('ata_identify')
    for guard in ('testw $0x200,0x62(%r8) je ', 'and $0xd000,%eax cmp $0x5000,%eax je ',
                  'mov 0x78(%r8),%eax cmp $0x8,%eax jb ', 'cmp $0xfffffff,%eax ja '):
        if guard not in identify:
            return 'ATA identify'
    ps2=asm('ps2_next')
    if 'mov $0x4e20,%ecx' not in ps2 or 'loop ' not in ps2:
        return 'i8042 timeout'
    return 'OK'


CASES=[
    ('vga-bound',PS2,'cmp $2000,%ecx','cmp $1920,%ecx','screen'),
    ('scroll','arch/x86_64/serial.S','mov $480,%ecx','mov $440,%ecx','screen'),
    ('limit','src/keyboard.goose','count+1 < limit','count+2 < limit','line'),
    ('scancode','src/keyboard.goose','sc < ascii.len','sc < 32','line'),
    ('poll','src/keyboard.goose','trial in 512','trial in 0','line')
]


def screen(qemu,kernel,iso=False):
    prog=Path('build/hw-scroll')
    snaps=[]
    if iso:
        out=guest.run(qemu,kernel,[],'',extra=['-vga','std','-cdrom','build/avis.iso','-boot','d'],screen=snaps)
        require(out==apps.success(apps.HELLO),'ISO static')
    else:
        out=guest.run(qemu,kernel,[prog,prog],'avis-run',extra=['-vga','std'],screen=snaps)
        require(out==apps.success(prog,b'0123456789\n'*32+b'Merhaba\n')*2,'COM1 scroll')
    vga=snaps[0]
    rows=[vga[i:i+160:2].rstrip() for i in range(0,4000,160)]
    return b'Merhaba' in rows and all(attr==7 for attr in vga[1::2]) and (
           iso or rows[:21]==[b'0123456789']*21)


def keyboard(qemu,kernel,overflow=False):
    keys=[*'merhabx','backspace','a','ret']
    body=b'merhaba\n'
    if overflow:
        keys=['a']*82+['ret']
        body=b'a'*79+b'\n'
    def send(vm,log,tmp):
        for turn in (1,2):
            end=time.monotonic()+6
            # GDB may stop the VM during libc startup. The virtual i8042 has
            # limited queue space, so wait for the actual stdin call.
            marker=tmp/'stdin-ready'
            # GDB writes the marker while stopped. QEMU drops keys that
            # arrive before the vCPU resumes from this breakpoint.
            while (not marker.exists() or marker.stat().st_size<turn or
                   not boot.monitor(vm,'query-status')['running']):
                if time.monotonic()>end:
                    raise RuntimeError('keyboard startup')
                time.sleep(.002)
            for key in keys:
                require(not boot.hmp(vm,'sendkey '+key+' 1'),'sendkey')
                time.sleep(.004)
    snaps=[]
    exe=Path('build/hw-input')
    for _ in range(2):
        linux=sp.run([exe],input=body,capture_output=True,timeout=3)
        require((linux.stdout,linux.stderr,linux.returncode)==(body,b'',0),'Linux stdin')
    out=guest.run(qemu,kernel,[exe,exe],'avis-run',extra=['-vga','std'],shift=3,
                  action=send,screen=snaps,fd=1)
    expected=(b'APP BEGIN\n'+body+b'\nAPP EXIT 0 REAP 248 OK\n')*2
    if out!=expected:
        print(repr(out),file=sys.stderr)
    return out==expected and snaps[0][::2].count(body[:-1])==2


if __name__=='__main__':
    signal.signal(signal.SIGALRM,apps.timeout)
    if sys.argv[1]=='probe':
        qemu,kernel,label=sys.argv[2:]
        verdict='OK'
        if label in {x[0] for x in STATIC}:
            verdict=limits(kernel)
        elif label in ('scroll','vga-bound'):
            if not screen(qemu,kernel):
                verdict='screen'
        elif not keyboard(qemu,kernel,label=='limit'):
            verdict='line'
        print(verdict)
        sys.exit(int(verdict!='OK'))
    goose,qemu=sys.argv[1:]
    require(limits('avis-kernel')=='OK','controller programming')
    require(screen(qemu,'avis-kernel'),'scroll')
    print('VGA B8000: 80 x 25 attributes, 32 lines x2, Merhaba OK',flush=True)
    for overflow in [False,True]:
        require(keyboard(qemu,'avis-kernel',overflow),'keyboard')
        print('QMP set 1 backspace, enter, Linux, COM1, VGA x2 overflow',overflow,flush=True)
    require(screen(qemu,'avis-kernel',True),'ISO')
    print('BIOS ISO AVIS halt, VGA, COM1 and hello-static OK')
    args=[Path(x).read_bytes() for x in ['build/cdboot.bin','avis-kernel','build/hello-static']]
    require(cd.image(*args)==Path('build/avis.iso').read_bytes(),'ISO reproducibility')
    verdict=[]
    for bound in (193,192):
        env={'__name__':'iso_probe'}
        src=Path('tests/iso.py').read_text()
        require(src.count('count>192')==1,'ISO guard')
        exec(src.replace('count>192','count>'+str(bound)),env)
        try:
            env['image'](args[0],args[1],bytes(2048*(193-cd.blocks(len(args[1])))))
            verdict.append(1)
        except ValueError as err:
            require(str(err)=='CD extent','wrong failure')
            verdict.append(0)
    require(verdict==[1,0],'ISO limit')
    print('ISO 193 sectors | 1 -> 0')
    variants.run(goose,qemu,__file__,STATIC+CASES)
