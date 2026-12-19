"""Static fork family and executable replacement. No host path in the guest."""
import re
import resource
import signal
import struct
import subprocess as sp
import sys
from tempfile import TemporaryDirectory
from pathlib import Path

import apps
from apps import require
import guest
import variants

SRC = 'src/process.goose'
ADOPT=[
    ('reparent',SRC,'p[i*STRIDE+1] = 0;', 'p[i*STRIDE+1] = 9;', 'adopt'),
    ('ordered-pid','src/syscall.goose','number == 39 { result = who+1;', 'number == 39 { result = who+2;', 'adopt')
]

def adopt(qemu,kernel):
    trace=[]
    out=guest.run(qemu,kernel,['build/adopt']*2,'avis-run',shift=1,fd=0,observe=("",trace))
    if re.findall(r'^STATUS (\d+)$',trace[0],re.M)!=['23','17','0']*2:
        return 'adopt'
    return 'OK' if re.fullmatch(rb'(APP BEGIN\npid 2 alive\n\nAPP EXIT 23 REAP \d+ OK\n){2}',out) else 'adopt'

CASES = [
    ('thread','src/syscall.goose','if b == 0 { result = fork_process', 'if a == 0x10100 { result = -38; } else if b == 0 { result = fork_process','step 1'),
    ('ECHILD',SRC,'if !found { return -10; }','if !found { return -22; }','step 2'),
    ('format',SRC,'restore_task(s,frame);\n        return -8;', 'restore_task(s,frame);\n        return -2;', 'step 3'),
    ('exec-perm',SRC,'if n.kind != 5 { return -13; }','if false { return -13; }','step 4'),
    ('pid-limit',SRC,'if id == TASKS { return -11; }','if id >= TASKS-1 { return -11; }','step 6'),
    ('wait-status','src/syscall.goose','((frame[9] & 255) as i64)*256','((frame[9] & 255) as i64)*128','step 7'),
    ('exec-argv',SRC,'if which == 0 { put64(staging,0,((end-8)/8) as u64); }',
     'if which == 0 { put64(staging,0,1); }','step 8')
]


LIFE=[
    ('orphan',SRC,'p[i*STRIDE+1] = 1;', 'p[i*STRIDE+1] = (who+1) as u8;', 'life 14'),
    ('argv-limit',SRC,'if i == 16 { return -7; }','if i == 16 { return -14; }','life 2'),
    ('CLOEXEC',SRC,'if handles[i].cloexec { handles[i] = Handle { .. }; }','if false { handles[i] = Handle { .. }; }','life 8'),
    ('exec-fs',SRC,'    app_set_fs(0);','','life 10'),
    ('exec-fp','arch/x86_64/application.S','mov %rdi,app_root(%rip)\n    mov $clean_fp,%esi',
     'mov %rdi,app_root(%rip)\n    mov $app_fp,%esi','life 11'),
    ('rollback',SRC,'restore_task(s,frame);\n        return -8;',
     'restore_task(s,frame);\n        app_set_fs(0);\n        return -8;','life 6'),
    ('fork-copy',SRC,'proc_copy(buf[VM_PT],buf[i*PAGE]);',
     'proc_copy(buf[VM_PT],buf[i*PAGE]);\n        if i >= first_leaf && elf64(buf,VM_PT+272) == 17 { buf[VM_PT+272] = 0; }','life 15'),
    ('reap',SRC,'for i in p.len { p[i] = 0; }','for i in p.len { if i > 0 { p[i] = 0; } }','unwiped')
]


MAPPED = [
    ('mapped-copy',SRC,'proc_copy(buf[VM_PT+CHILD_PAGE*PAGE],buf[VM_DATA+i*PAGE]);',
     'vm_wipe(buf,VM_PT+CHILD_PAGE*PAGE);','mapped 25'),
    ('mapped-none',SRC,'(phys as u64) | (rec & 7);','(phys as u64) | (rec & 7) | 2;','mapped 36'),
    ('cursor',SRC,'if !close && i != who { put64','if false { put64','mapped 14'),
    ('reopen',SRC,'short_store(p,index,0);','', 'mapped 14'),
]


def mapped(qemu,kernel,drive=None):
    payload=b'MerhabaOK\n' if drive is None else b'OK\n'
    files=['build/maps.avfs'] if drive is None else []
    args='avis-run fs x' if drive is None else 'avis-run disk'
    extra=[] if drive is None else ['-drive',f'file={drive},format=raw,if=ide']
    out=guest.run(qemu,kernel,files+['build/fork-map']*2,args,extra,
                  shift=2,fd=1 if kernel=='avis-kernel' else None)
    if re.fullmatch(rb'(APP BEGIN\n'+payload+rb'\nAPP EXIT 0 REAP [1-9]\d* OK\n){2}',out):
        return 'OK'
    hit=re.search(rb'APP EXIT ([1-9]\d*) REAP ',out)
    require(hit is not None,repr(out))
    return 'mapped '+hit[1].decode()


def native_map(disk=False):
    files=[(1,b'data',b'Merhaba\n'),(5,b'bad',b'no'),(5,b'tiny',apps.HELLO.read_bytes())]
    if not disk:
        fixture('maps',files)
    with TemporaryDirectory(dir='build') as tmp:
        for _,name,data in files:
            path=Path(tmp)/name.decode()
            path.write_bytes(data)
            path.chmod(0o755)
        for _ in range(2):
            r=sp.run([Path('build/fork-map').resolve()]+([] if disk else ['x']),cwd=tmp,
                     capture_output=True,timeout=5)
            require((r.stdout,r.stderr,r.returncode)==(b'OK\n' if disk else b'MerhabaOK\n',b'',0),repr(r))


def life(qemu,kernel):
    raw = Path('build/clone-contract')
    try:
        out=guest.run(qemu,kernel,['build/life.avfs',raw,raw],'avis-run fs adopt')
    except apps.Mismatch as err:
        if str(err)=='kernel stop 0xe609':
            return 'unwiped'
        raise
    codes=re.findall(rb'APP EXIT (\d+) REAP 25 OK',out)
    require(len(codes)==2 and codes[0]==codes[1],repr(out))
    if codes[0]!=b'0':
        return 'life '+codes[0].decode()
    require(out==b'APP BEGIN\n\nAPP EXIT 0 REAP 25 OK\n'*2,repr(out))
    return 'OK'


def fixture(name,files):
    image = Path('build')/(name+'.avfs')
    header = struct.pack('<4sII',b'AVFS',1,len(files))
    body = b''
    for kind,label,data in files:
        header += struct.pack('<4I64s',0,kind,len(label),len(data),label)
        body += data
    image.write_bytes(header+body)
    return image


def probe(qemu,kernel):
    raw = Path('build/proc-contract')
    out = guest.run(qemu,kernel,['build/proc.avfs',raw,raw],'avis-run fs line',shift=0)
    codes = re.findall(rb'APP EXIT (\d+) REAP \d+ OK',out)
    require(len(codes)==2 and codes[0]==codes[1],repr(out[:100]))
    if codes[0]!=b'0':
        return 'step '+codes[0].decode()
    require(out==apps.success(raw,b'Merhaba'*100)*2,'100 fork/exec/wait')
    return 'OK'


def compare(qemu,exe,files,args):
    prog = Path('build')/exe
    out = guest.run(qemu,'avis-kernel',files+[prog,prog],args,fd=1)
    bodies=re.findall(rb'APP BEGIN\n(.*?)\nAPP EXIT 0 REAP \d+ OK\n',out,re.S)
    require(len(bodies)==2 and out==b''.join(b'APP BEGIN\n'+b+b'\nAPP EXIT 0 REAP 252 OK\n' for b in bodies),repr(out))
    if exe=='fork-tree':
        require(bodies==[b'child 0 pid 2\nchild 1 pid 3\nchild 2 pid 4\n10 11 12\n']*2,repr(bodies))
    for body in bodies:
        linux = sp.run(['./'+exe],cwd='build',capture_output=True,timeout=8)
        require(linux.returncode==0 and linux.stderr==b'',exe+' native')
        if exe=='fork-tree':
            def ordered(data):
                rows=data.splitlines(keepends=True)
                require(len(rows)==4 and rows[-1]==b'10 11 12\n',repr(rows))
                pairs=[re.fullmatch(rb'child ([012]) pid ([1-9][0-9]*)\n',x) for x in rows[:-1]]
                require(all(pairs) and len({p[2] for p in pairs})==3,'unique PIDs')
                return sorted(p[1] for p in pairs)
            require(ordered(body)==ordered(linux.stdout)==[b'0',b'1',b'2'],'tree')
        else:
            require(body==linux.stdout,repr(body))
        print(exe, 'Linux',linux.stdout,'Avis',body,'exit 0',flush=True)


if __name__=='__main__':
    signal.signal(signal.SIGALRM,apps.timeout)
    resource.setrlimit(resource.RLIMIT_CORE,(0,0))
    if sys.argv[1]=='probe':
        run=life if sys.argv[4] in {row[0] for row in LIFE} else probe
        if sys.argv[4] in {row[0] for row in MAPPED}:
            run=mapped
        if sys.argv[4] in {row[0] for row in ADOPT}: run=adopt
        verdict=run(*sys.argv[2:4])
        print(verdict)
        sys.exit(int(verdict!='OK'))
    goose,qemu=sys.argv[1:]
    image=fixture('exec',[(5,b'hello-libc',Path('build/hello-libc').read_bytes())])
    for prog in ('fork-tree','fork-fault'):
        compare(qemu,prog,[],'avis-run')
    compare(qemu,'exec-test',[image],'avis-run fs line')
    fixture('proc',[(5,b'tiny',apps.HELLO.read_bytes()),(5,b'bad',b'no'),(1,b'note',b'text')])
    require(probe(qemu,'avis-kernel')=='OK','proc-contract')
    print('PID 17 -> EAGAIN, 100 fork/exec/wait x2, no live frames, slots wiped',flush=True)
    raw=Path('build/clone-contract')
    fixture('life',[(5,b'clone-contract',raw.read_bytes()),(5,b'bad',b'no'),(1,b'note',b'text')])
    with TemporaryDirectory(dir='build') as work:
        root=Path(work)
        for name,data in [('clone-contract',raw.read_bytes()),('bad',b'no'),('note',b'text')]:
            path=root/name
            path.write_bytes(data)
            path.chmod(0o755)
        for _ in range(2):
            run=sp.run(['./clone-contract'],cwd=root,capture_output=True,timeout=4)
            require((run.stdout,run.stderr,run.returncode)==(b'',b'',0),'clone-contract native')
    require(life(qemu,'avis-kernel')=='OK','clone-contract')
    print('CLOEXEC, inherited fd, FS, MXCSR, failed exec x2; guest E2BIG and orphan adopted',flush=True)
    native_map()
    require(mapped(qemu,'avis-kernel')=='OK','fork-map')
    print('fork-map: private pages, hole, PROT_NONE, shared cursor, reopen and exec Linux = Avis x2')
    require(adopt(qemu,"avis-kernel")=="OK","adopt")
    print("PID 1 exit 23, PID 2 adopted, fork/wait 3, normal return x2")
    variants.run(goose,qemu,__file__,ADOPT+MAPPED+LIFE+CASES)
