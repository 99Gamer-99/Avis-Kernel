"""Load the host's real runtime linker and PIE programs, never the host FS."""
from pathlib import Path
from tempfile import TemporaryDirectory
import hashlib
import os
import re
import signal
import struct
import subprocess as sp
import sys

import apps
from apps import require
import guest
import variants

BUILD = Path('build')
MAIN = BUILD/'hello-dyn'
MATH = BUILD/'hello-math'
LINKER = Path('/lib64/ld-linux-x86-64.so.2')
LIBS = [LINKER, Path('/usr/lib/libc.so.6'), Path('/usr/lib/libm.so.6')]
IMAGE = 'src/application.goose'
LOADER = 'src/loader.goose'
ERRORS = {'missing': '46 ENOENT', 'permission': '47 EACCES', 'bad-ld': '48 ENOEXEC',
          'nested': '48 ENOEXEC', 'relative': '48 ENOEXEC', 'parent': '48 ENOEXEC',
          'long': '49 ENAMETOOLONG', 'size': '48 ENOEXEC', 'nul': '48 ENOEXEC',
          'overflow': '48 ENOEXEC', 'wx': '48 ENOEXEC', 'budget': '50 ENOMEM'}
CASES = [
    ('aslr',IMAGE,'0x400000 + (offsets[0] & 0x07fff000)','0x400000','fixed'),
    ('dynamic-exec','src/process.goose','prepare_image(file,buf)','validate_image(file)','dynamic child'),
    ('permission',IMAGE,'ld.kind != 5','ld.kind != 1 && ld.kind != 5','permission'),
    ('relative',IMAGE,"file[at] != '/' || ",'','relative'),
    ('parent',IMAGE,'if i+2 <= n &&','if false && i+2 <= n &&','parent'),
    ('long',IMAGE,'length > PATH_CAP','length > PATH_CAP+1','long'),
    ('nul',IMAGE,'if file[at+i] == 0','if false','nul'),
    ('nested',LOADER,'bias != PIE_BASE || ld_header != 0','bias == 0','nested'),
    ('AT_BASE',IMAGE,'aux+232,LD_BASE','aux+232,LD_BASE+PAGE','auxv'),
    ('AT_ENTRY',IMAGE,'aux+24, image_pc','aux+24, image_pc+8','auxv'),
    ('AT_PHDR',IMAGE,'aux+40, phdr_va as u64','aux+40, (phdr_va+8) as u64','auxv'),
    ('AT_RANDOM',IMAGE,'aux+88, STACK_END-96','aux+88, STACK_END-80','auxv'),
    ('ld-entry',IMAGE,'ld_pc = image_pc;','ld_pc = image_pc+8;','auxv'),
    ('wx',LOADER,'if (flags & 3) == 3','if bias == 0 && (flags & 3) == 3','wx'),
    ('budget',IMAGE,'code == 30 || code == 50','code == 50','budget'),
    ('writev','src/syscall.goose','(pie || console_boot) && number == 20','(pie || console_boot) && number == 999','stderr'),
    ('two-pt','src/vma.goose','let DYN_PAGES = 4096;','let DYN_PAGES = 512;','mapping'),
]


def headers(data,kind):
    start, = struct.unpack_from('<Q',data,32)
    count, = struct.unpack_from('<H',data,56)
    return [h for h in range(start,start+count*56,56) if struct.unpack_from('<I',data,h)[0]==kind]


def volume(dst,case,extra=()):
    ld,c,m = [bytearray(f.read_bytes()) for f in LIBS]
    if case=='bad-ld':
        ld[0]=0
    if case=='nested':
        struct.pack_into('<I',ld,headers(ld,0x6474e551)[0],3)
    if case=='budget':
        struct.pack_into('<Q',ld,headers(ld,1)[-1]+40,256*4096)
    if case=='wx':
        struct.pack_into('<I',ld,headers(ld,1)[1]+4,7)
    if case=='overflow':
        struct.pack_into('<Q',ld,headers(ld,1)[1]+16,2**64-1)
    items=[(0,2,'lib64',b''),(0,2,'usr',b''),(2,2,'lib',b''),(0,3,'lib',b'usr/lib'),
           (1,1 if case=='permission' else 5,'absent' if case=='missing' else LINKER.name,ld),
           (3,1,'libc.so.6',c),(3,1,'libm.so.6',m)]
    if case=='fork':
        items.extend([(0,5,'hello-dyn',MAIN.read_bytes()),(0,5,'invalid',b'bad')])
    items.extend(extra)
    dst.write_bytes(struct.pack('<4sII',b'AVFS',1,len(items))+
                    b''.join(struct.pack('<4I64s',p,k,len(n),len(d),n.encode()) for p,k,n,d in items)+
                    b''.join(d for *_,d in items))
    return dst


def boot(qemu,kernel,files,**kw):
    arg=kw.pop('arg','')
    return guest.run(qemu,kernel,files,'avis-run dyn'+arg,shift=1,**kw)


def error(qemu,kernel,root,case):
    data=bytearray(MAIN.read_bytes())
    h,=headers(data,3)
    pos=struct.unpack_from('<Q',data,h+8)[0]
    if case=='long':
        struct.pack_into('<Q',data,h+32,1026)
    if case=='size':
        struct.pack_into('<Q',data,h+8,2**64-1)
    if case=='nul':
        data[pos+3]=0
    if case=='relative':
        data[pos]=ord('x')
    if case=='parent':
        data[pos:pos+4]=b'/../'
    prog=root/'bad'
    prog.write_bytes(data)
    out=boot(qemu,kernel,[volume(root/'volume',case),prog,apps.HELLO])
    expected=('ELF REJECT '+ERRORS[case]+'\n').encode()+apps.success(apps.HELLO)
    return 'OK' if out==expected else case


def entry_check(qemu,kernel,img,program,arg,samples=None):
    """Sample the real stack before ld.so executes its first instruction."""
    data=program.read_bytes()
    addr=struct.unpack_from('<Q',LINKER.read_bytes(),24)[0]
    main=struct.unpack_from('<Q',data,24)[0]
    acct=2 if arg else 1
    script=f'''hbreak *{apps.read_symbols(kernel)['app_user_return']}
commands
silent
set $u=*(unsigned long*)($rsp+160)
if *(unsigned long*)($rsp+120)==0 && $u==0x3ffff000-400 && *(unsigned long*)($rsp+136)>=0x10000000
printf "ENTRY %lx %lx",*(unsigned long*)($rsp+136),$u
set $j=0
while $j<{acct+3+34}
  printf " %lx",*((unsigned long*)$u+$j)
  set $j=$j+1
end
printf "\\n"
end
continue
end'''
    trace=[]
    out=boot(qemu,kernel,[img,program,program],arg=arg,fd=0,observe=(script,trace))
    frames=re.findall(r'^ENTRY (.+)$',trace[0],re.M)
    if len(frames)!=2:
        return 'auxv'
    for frame in frames:
        pc,sptr,*w=[int(k,16) for k in frame.split()]
        if sptr%16 or w[0]!=acct or w[1]!=0x3ffff000-80 or w[acct+1:acct+3]!=[0,0]:
            return 'auxv'
        pairs=w[acct+3:]
        aux=dict(zip(pairs[::2],pairs[1::2]))
        base=aux.get(3,0)-64
        ld=pc-addr
        if base%4096 or ld%4096 or not 0x400000<=base<0x8400000 or not 0x10000000<=ld<0x18000000:
            return 'auxv'
        if samples is not None: samples.append((base,ld))
        if aux!={0:0,3:base+64,4:56,5:struct.unpack_from('<H',data,56)[0],6:4096,
                 7:ld,8:0,9:base+main,11:1000,12:1000,13:1000,14:1000,16:0x07000001,
                 17:100,23:0,25:0x3ffff000-96,31:0x3ffff000-80}:
            return 'auxv'
    code=42 if arg else 0
    body=b'Merhaba\n' if program==MAIN else b'sqrt=9\n'
    if not re.fullmatch(rb'(?:APP BEGIN\n'+body+rb'\nAPP EXIT '+str(code).encode()+rb' REAP \d+ OK\n){2}',out):
        return 'mapping'
    guest.check_fds(trace[0],out,1)
    return 'OK'


def absent(qemu,kernel,root,img):
    data=MATH.read_bytes()
    require(data.count(b'libm.so.6')==1,'libm')
    path=root/'without'
    path.write_bytes(data.replace(b'libm.so.6',b'libX.zz.6'))
    path.chmod(0o700)
    p=sp.run(['without'],executable=str(path),capture_output=True,timeout=5,env={'LC_ALL':'C'})
    require(p.returncode==127 and p.stdout==b'' and b'libX.zz.6' in p.stderr,'missing DSO Linux')
    trace=[]
    out=boot(qemu,kernel,[img,path,MAIN],fd=0,observe=('',trace))
    return 'OK' if (out.startswith(b'APP BEGIN\n'+p.stderr+b'\nAPP EXIT 127 REAP ') and
                    re.search(rb'APP BEGIN\nMerhaba\n\nAPP EXIT 0 REAP \d+ OK\n$',out) and
                    'VECTOR 2 ' in trace[0]) else 'stderr'


def probe(qemu,kernel,case):
    with TemporaryDirectory(dir=BUILD) as tmp:
        root=Path(tmp)
        if case in ERRORS:
            return error(qemu,kernel,root,case)
        img=volume(root/'volume','')
        if case=='aslr':
            boots=[]
            for _ in range(4):
                samples=[]
                require(entry_check(qemu,kernel,img,MAIN,'',samples)=='OK','entropy run')
                boots.append(samples[0])
                if len({b for b,l in boots})>1 and len({l for b,l in boots})>1:
                    if kernel=='avis-kernel': print('PIE/ld boot bases',boots,'same output x2')
                    return 'OK'
            return 'fixed'
        if case=='dynamic-exec':
            img=volume(root/'fork','fork')
            out=guest.run(qemu,kernel,[img,BUILD/'dyn-fork',BUILD/'dyn-fork'],'avis-run fs arg',shift=0)
            if re.fullmatch(rb'(APP BEGIN\nMerhaba\nparent\n\nAPP EXIT 0 REAP \d+ OK\n){2}',out):
                return 'OK'
            require(re.fullmatch(rb'(APP BEGIN\n\nAPP EXIT 4 REAP \d+ OK\n){2}',out),repr(out))
            return 'dynamic child'
        if case=='writev':
            return absent(qemu,kernel,root,img)
        return entry_check(qemu,kernel,img,MAIN,'')


def test(goose,qemu):
    kernel='avis-kernel'
    print('Linux',os.confstr('CS_GNU_LIBC_VERSION'))
    for obj in LIBS:
        print(obj,obj.stat().st_size,hashlib.sha256(obj.read_bytes()).hexdigest())
    img=volume(BUILD/'dyn.avfs','')
    for prog,body in [(MAIN,b'Merhaba\n'),(MATH,b'sqrt=9\n')]:
        data=prog.read_bytes()
        require(data[:6]==b'\x7fELF\x02\x01' and data[16:18]==b'\x03\0','PIE type')
        head=sp.check_output(['readelf','-lWd',prog])
        require(b'INTERP' in head and b'libc.so.6' in head and
                (prog!=MATH or b'libm.so.6' in head),'needed')
        for arg in ('',' 42'):
            for _ in range(2):
                linux=sp.run([prog,*arg.split()],capture_output=True,timeout=5)
                require((linux.stdout,linux.stderr,linux.returncode)==(body,b'',42 if arg else 0),prog.name)
            require(entry_check(qemu,kernel,img,prog,arg)=='OK',prog.name+' stack or output')
            print(prog.name,arg,'Linux = Avis x2',body,linux.returncode,'auxv OK',flush=True)
        apps.reject(qemu,kernel,prog,7)
    require(probe(qemu,kernel,'aslr')=='OK','ASLR')
    require(probe(qemu,kernel,'dynamic-exec')=='OK','dynamic fork exec')
    print('fs: dynamic parent + failed exec + fork + dynamic child exec 42 x2')
    for case,why in ERRORS.items():
        require(probe(qemu,kernel,case)=='OK',case)
        print('dynamic reject',case,why,'next OK',flush=True)
    require(probe(qemu,kernel,'writev')=='OK','writev')
    print('missing library: Linux = Avis stderr and exit 127, next PIE OK',flush=True)
    variants.run(goose,qemu,__file__,CASES)


if __name__=='__main__':
    signal.signal(signal.SIGALRM,apps.timeout)
    if sys.argv[1]=='probe':
        result=probe(*sys.argv[2:])
        print(result)
        sys.exit(int(result!='OK'))
    test(*sys.argv[1:])
