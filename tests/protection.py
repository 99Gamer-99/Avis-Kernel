"""Check hardware denials on the private boot fixture. No untrusted input."""
import json
from pathlib import Path
import signal
import subprocess
import sys
from tempfile import TemporaryDirectory

import apps
from apps import require
import boot
import guest
import slides
import variants

BOOT = 'arch/x86_64/boot.S'
VM = 'arch/x86_64/spaces.S'
IRQ = 'arch/x86_64/interrupts.S'
ACCESS = {
    'hw-smep': ('mov $UCODE, %eax\n    call *%rax', 17, 0x40000000),
    'hw-smap-read': ('mov UDATA, %rax', 1, 0x40001000),
    'hw-smap-write': ('movq $0, UDATA', 3, 0x40001000),
}


def attempt(name):
    # The executable page contains only RET at the probed site. A permitted
    # access must reach the separate failure halt, never a guest program.
    text = Path(VM).read_text()
    site = '    mov %rsi, %cr3\n'
    block = text[text.index(site):text.index('user_code:')+len('user_code:')]
    return (VM,block,block.replace(site,site+'    '+ACCESS[name][0]+'''
    mov $0xe5ff, %edi
    jmp stop_boot
''')+'\n    ret')


def probe(qemu,kernel,name):
    sym = apps.read_symbols(kernel)
    with TemporaryDirectory(dir='build') as tmp:
        trace = Path(tmp)/'interrupts'
        cmd = [qemu,'-machine','pc-i440fx-11.1,accel=tcg','-cpu',boot.CPU,'-smp','1',
               '-icount','shift=5','-m','128M','-nodefaults','-display','none','-no-reboot',
               '-kernel',kernel,'-qmp','stdio','-d','int','-D',str(trace)]
        signal.alarm(10)
        with subprocess.Popen(cmd,stdin=-1,stdout=-1,text=True) as vm:
            try:
                require('QMP' in json.loads(vm.stdout.readline()),'QMP')
                boot.monitor(vm,'qmp_capabilities')
                regs,rax = boot.wait_idle(vm,sym)
                boot.monitor(vm,'quit')
                vm.wait(timeout=3)
            finally:
                if vm.poll() is None:
                    vm.kill()
        signal.alarm(0)
        events = list(boot.interrupt_log(trace))
        require(events,'empty trace')
        vector,error,cpl,cpu = events[-1]
        if name in ACCESS:
            _,code,addr = ACCESS[name]
            if rax==0xe5ff:
                require((vector,error,cpl)==(49,0,0),'unexpected path')
                return 'access granted'
            require(rax==0xe10e and (vector,error,cpl)==(14,code,0) and
                    cpu['CR2']==addr and cpu['CR4']&0x300000==0x300000 and
                    not cpu['RFL']&0x40000,(hex(rax),vector,error,cpl,hex(cpu['CR2'])))
        else:
            if rax==0xe10e:
                require((vector,error,cpl)==(14,1,0) and cpu['CR2']==0x40001000,'counter fault')
                return 'counter denied'
            if rax==0xe5ff:
                return 'AC leaked'
            boot.check_return(regs,rax,sym)
            require(any(v==128 and c==3 and r['RFL']&0x40000 for v,e,c,r in events)
                    or name!='hw-entry','missing AC input')
            require(boot.register(regs,'RFL',8)&0x40000==0,'AC at idle')
        return 'OK'


def main(goose,qemu):
    out = guest.run(qemu,'avis-kernel',[apps.HELLO]*2,'avis-run')
    require(out==apps.success(apps.HELLO)*2,'supervisor copy or normal return')
    for feature,code in [('nx',0xe401),('smep',0xe418),('smap',0xe419)]:
        cpu = boot.CPU.replace('+'+feature,'-'+feature) if feature!='nx' else boot.CPU+',-nx'
        slides.denied('avis-kernel',qemu,'protection_stop',code,cpu)
        print('CPU without',feature,'stopped before paging OK',flush=True)
    for label in ACCESS:
        mask = '0x200020' if label=='hw-smep' else '0x100020'
        variants.run(goose,qemu,__file__,[(label,BOOT,'0x300020',mask,'access granted')],
                     fixture=attempt(label))
    check = '''
    pushfq
    testq $0x40000,(%rsp)
    pop %rcx
    jz 9f
    mov $0xe5ff, %edi
    jmp stop_boot
9:'''
    # Set AC at CPL3 in the test only. Test AC before the fixed counter
    # window opens and separately immediately after that window closes.
    source = Path(VM).read_text()
    block = source[source.index('vm_leave:'):source.index('    int $128')]
    entry = block.replace('    stac',check+'\n    stac')+'    pushfq\n    orq $0x40000,(%rsp)\n    popfq\n'
    variants.run(goose,qemu,__file__,[('hw-entry',IRQ,'    clac','    nop','AC leaked')],
                 fixture=(VM,block,entry))
    variants.run(goose,qemu,__file__,[('hw-close',VM,'    clac','    nop','AC leaked')],
                 fixture=(VM,'    clac','    clac'+check))
    variants.run(goose,qemu,__file__,[('hw-counter',VM,'    stac','    nop','counter denied')])


if __name__=='__main__':
    if sys.argv[1]=='probe':
        result = probe(*sys.argv[2:])
        print(result)
        sys.exit(int(result!='OK'))
    main(*sys.argv[1:])
