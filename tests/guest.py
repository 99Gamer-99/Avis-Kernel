"""Bounded QMP harness for high syscall rates, with real idle and PFN checks."""
import json
import re
from contextlib import ExitStack
from pathlib import Path
import signal
import subprocess as sp
from tempfile import TemporaryDirectory
import time

import apps
import boot
from apps import require


def observe_fds(stack,tmp,kernel,sym,extra):
    """Collect each console syscall while CR3 still selects the caller."""
    script=tmp/'streams.gdb'
    script.write_text(f"""set confirm off
set pagination off
set architecture i386:x86-64
target remote {tmp.relative_to(Path.cwd())}/dbg
hbreak *{sym['app_run']}
commands
silent
printf "STARTFD\\n"
continue
end
hbreak *{sym['app_syscall']}
commands
silent
if $rax==60 || $rax==231
  printf "STATUS %ld\\n",$rdi
end
if $rax==0 && $rdi==0
  python open("{tmp}/stdin-ready","ab").write(b"r")
end
if $rax==20 && $rdi==2
  printf "VECTOR %ld %ld\\n",$rdi,$rdx
end
if $rax==1 && ($rdi==1 || $rdi==2)
  printf "FD %ld %ld\\n",$rdi,$rdx
end
continue
end
{extra}
hbreak *{sym['idle']}
continue
detach
""")
    proc=stack.enter_context(sp.Popen(['gdb','-nx','-q','-batch',kernel,'-x',script],
                             stdout=sp.PIPE,stderr=sp.STDOUT,text=True))
    # Kill the observer before Popen.__exit__ waits in case of a QMP failure.
    stack.callback(lambda: proc.kill() if proc.poll() is None else None)
    return proc


def check_fds(trace,serial,fd):
    parts=trace.split('STARTFD\n')[1:]
    loads=serial.split(b'APP BEGIN\n')[1:]
    require(len(parts)==len(loads)==2,'fd loads '+trace[-160:])
    for part,load in zip(parts,loads):
        payload=load.split(b'\nAPP EXIT ',1)[0]
        writes=re.findall(r'^FD ([12]) (\d+)$',part,re.M)
        require(all(int(f)==fd for f,n in writes) and
                sum(int(n) for f,n in writes)==len(payload),repr((fd,writes,payload[:90])))


def run(qemu,kernel,files,cmdline,extra=(),action=None,shift=5,screen=None,fd=None,observe=None,cpu=boot.CPU,ram=128,relocate=None,cpus=1):
    sym=apps.read_symbols(kernel)
    with TemporaryDirectory(dir='build') as tmp:
        tmp=Path(tmp).resolve()
        log=tmp/'serial'
        cmd=[qemu,'-machine','pc-i440fx-11.1,accel=tcg','-cpu',cpu,'-smp',str(cpus),
             *([] if shift is None else ['-icount',f'shift={shift}']),'-m',f'{ram}M','-nodefaults','-display','none',
             '-no-reboot','-serial',f'file:{log}','-qmp','stdio']
        if kernel and files:
            cmd+=['-kernel',kernel,'-initrd',','.join(map(str,files)),'-append',cmdline]
        cmd.extend(extra)
        if fd is not None:
            cmd+=['-S','-chardev',f'socket,id=dbg,path={tmp.relative_to(Path.cwd())}/dbg,server=on,wait=off',
                  '-gdb','chardev:dbg']
        # A 1 MiB exchange includes thousands of GDB stops on reads and writes.
        bulk = cmdline.startswith('avis-run net ') and fd == 1
        signal.alarm(100 if bulk else 40)
        try:
            with ExitStack() as stack, sp.Popen(cmd,stdin=sp.PIPE,stdout=sp.PIPE,text=True) as vm:
                try:
                    require('QMP' in json.loads(vm.stdout.readline()),'QMP')
                    boot.monitor(vm,'qmp_capabilities')
                    if fd is not None:
                        watcher=observe_fds(stack,tmp,kernel,sym,observe[0] if observe else "")
                    if action:
                        action(vm,log,tmp)
                    if fd is not None:
                        trace=watcher.communicate(timeout=85 if bulk else 27)[0]
                        require(watcher.returncode==0,trace[-300:])
                    if relocate is not None:
                        sym=relocate(vm,sym)
                    regs,rax=boot.wait_idle(vm,sym)
                    boot.check_return(regs,rax,sym,apps.Mismatch)
                    read,low=boot.snapshot(vm,sym,tmp/'snapshot')
                    if screen is not None:
                        screen.append(low[0xb8000:0xb8000+4000])
                    states=boot.state_image(vm,read,sym,tmp/'meta')[0]
                    if ram>4096:
                        require(states[1<<20:].count(1) >= (ram-4096)*256,'high RAM missing')
                    boot.monitor(vm,'quit')
                    vm.wait(timeout=3)
                finally:
                    if vm.poll() is None:
                        vm.kill()
        finally:
            signal.alarm(0)
        require(2 not in states,'leak')
        if 'nic_mem' in sym:
            require(not any(low[sym['nic_mem']:sym['nic_end']]),'DMA buffers not cleared')
        for d in (*range(1,16), *range(144,173)):
            require(not read(sym['pd']+8*d),'live window '+str(d))
        for pt,size in [('scratch_pt',9*4096),('module_pt',9*4096),('fs_pt',8192),('vm_pt',9*4096),('tmp_pt',8*4096),('work_pt',4096)]:
            require(not any(low[sym[pt]:sym[pt]+size]),pt)
        serial=log.read_bytes().split(b'RECLAIM 14 ISOLATION OK\n',len(boot.CASES))
        require(len(serial)==len(boot.CASES)+1,'missing isolation')
        require(serial[0].startswith(b'AVIS\n'),'missing AVIS serial banner')
        if fd is not None:
            if observe:
                observe[1].append(trace)
            if fd:
                check_fds(trace,serial[-1],fd)
            if fd and kernel=='avis-kernel':
                print('write fd',fd,'x2',flush=True)
        return serial[-1]
