"""Measure the relocated kernel through QMP, never a guest debug interface."""
from pathlib import Path
import re
import struct
import sys
from tempfile import TemporaryDirectory
import time

import apps
from apps import require
import boot
import dynamic
import guest
import processes
import variants

IMAGE = 'build/avis-aslr'
SRC = 'src/application.goose'
STUB = 'arch/x86_64/relocate.S'
PROG = Path('build/slides')
FS = Path('build/slides.avfs')


def observe(vm, halted):
    deadline = time.monotonic()+6
    while True:
        boot.monitor(vm,'stop')
        status = boot.monitor(vm,'query-status')
        require(not status['running'] and status['status']=='paused','not paused')
        regs = boot.hmp(vm,'info registers')
        if 'HLT=1' in regs and halted(regs):
            return regs
        require(time.monotonic()<deadline,'missing expected halt')
        boot.monitor(vm,'cont')
        time.sleep(.05)


def relocated(vm, symbols):
    idle = symbols['idle']+1
    regs = observe(vm,lambda r:'CS64' in r and (boot.register(r,'RIP')-idle)%4096==0)
    delta = boot.register(regs,'RIP')-idle
    require(4096 <= delta <= 64*4096 and symbols['resident_end']+delta <= symbols['bss_end']
            <= 0x200000,'invalid kernel displacement')
    sym = {name:value+delta if symbols['image_start']<=value<=symbols['resident_end']
           else value for name,value in symbols.items()}
    with TemporaryDirectory(dir='build') as t:
        read,_ = boot.snapshot(vm,sym,Path(t)/'low')
        require(read(sym['pd']) & ~96 == sym['kernel_pt']|3,'low mapping')
        guards = set()
        for name in ('stack_bottom','pool','pool_b','irq_stacks','irq_b','user_stacks',
                     'user_b','emergency'):
            guards.update([sym[name]-4096,sym[name]+(57344 if name=='stack_bottom' else 8192)])
        for i in range(512):
            address = i*4096
            flags = (1<<63)|3
            if sym['image_start']<=address<sym['ro_start']:
                flags = 1
            elif sym['ro_start']<=address<sym['rw_start']:
                flags = (1<<63)|1
            got = read(sym['kernel_pt']+8*i)
            require(got==0 if address in guards else got & ~96 == address|flags,'page permissions')
    return sym


class Refused(Exception):
    pass


def denied(kernel,qemu,site,code,cpu=boot.CPU):
    expected = apps.read_symbols(kernel)[site]+1
    def check(vm,log,tmp):
        regs = observe(vm,lambda r:f'EIP={expected:08x}' in r)
        require(boot.register(regs,'EAX',8)==code and not log.read_bytes(),'early refusal')
        raise Refused
    try:
        guest.run(qemu,kernel,[apps.HELLO],'avis-run',cpu=cpu,action=check)
    except Refused:
        return
    raise AssertionError('bad input accepted')


def probe(qemu,kernel,label):
    kernel_slots,stacks,maps = set(),set(),set()
    changes = [False,False]
    def install(vm,sym):
        moved = relocated(vm,sym)
        kernel_slots.add(moved['image_start'])
        return moved
    for i in range(6):
        out = guest.run(qemu,kernel,[FS,PROG,apps.HELLO],'avis-run fs parent',shift=1,relocate=install)
        record = re.fullmatch(rb'APP BEGIN\n(.{4})\nAPP EXIT 0 REAP ([1-9]\d*) OK\n'
                              +re.escape(apps.success(apps.HELLO)),out,re.S)
        require(record and int(record[2])>200,repr(out))
        parent,child = record[1][:2],record[1][2:]
        for j,slots in enumerate((stacks,maps)):
            slots.update([parent[j],child[j]])
            changes[j] |= parent[j]!=child[j]
    if len(kernel_slots)<2:
        return 'fixed kernel'
    if len(stacks)<2 or not changes[0]:
        return 'fixed stack'
    if len(maps)<2 or not changes[1]:
        return 'fixed mmap'
    return 'OK'


def main(goose,qemu):
    processes.fixture('slides',[(5,b'self',PROG.read_bytes()),(5,b'bad',b'x')])
    require(probe(qemu,IMAGE,'normal')=='OK','fixed layout')
    print('ASLR six boots, guards, fork, failed and successful exec, mapping bounds OK',flush=True)
    denied(IMAGE,qemu,'slide_failed',0xe402,boot.CPU.replace('+rdrand','-rdrand'))
    sym = apps.read_symbols(IMAGE)
    with TemporaryDirectory(dir='build') as tmp:
        root = Path(tmp)
        img = dynamic.volume(root/'volume','')
        out = guest.run(qemu,IMAGE,[img,dynamic.MAIN,apps.HELLO],'avis-run dyn',shift=1,relocate=relocated)
        require(re.fullmatch(rb'APP BEGIN\nMerhaba\n\nAPP EXIT 0 REAP \d+ OK\n'
                            +re.escape(apps.success(apps.HELLO)),out),repr(out))
        at = sym['slide_table']-sym['image_start']
        original = Path(IMAGE).read_bytes()
        first, = struct.unpack_from('<I',original,at+4)
        for pos,value in [(0,0),(0,1024),(4,sym['_start']-1),(4,sym['load_end']-3),(8,first)]:
            data = bytearray(original)
            struct.pack_into('<I',data,at+pos,value)
            (root/'bad').write_bytes(data)
            denied(root/'bad',qemu,'slide_bad',0xe403)
    print('ASLR PIE, missing source and five invalid relocation tables OK',flush=True)
    cases = [('slide-kernel',STUB,'and $63,%eax','and $0,%eax','fixed kernel'),
             ('slide-stack',SRC,'(draws[0] & 255)','(draws[0] & 0)','fixed stack'),
             ('slide-mmap',SRC,'(draws[1] & 127)','(draws[1] & 0)','fixed mmap')]
    variants.run(goose,qemu,__file__,cases,image=IMAGE)


if __name__=='__main__':
    if sys.argv[1]=='probe':
        result = probe(*sys.argv[2:])
        print(result)
        sys.exit(int(result!='OK'))
    main(*sys.argv[1:])
