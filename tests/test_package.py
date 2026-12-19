"""Only run purpose-built Type 2 fixtures. Changes to the launcher run in Avis."""
from pathlib import Path
from tempfile import TemporaryDirectory
import re
import resource
import signal
import struct
import subprocess as sp
import sys
import zlib

import apps
import extracted
from apps import require
from appimage.make_fixture import build
from appimage.large_fixture import build_large, direct_fragment, GOOD, BAD
import guest

LAUNCH=Path('build/avis-appimage')
SOURCE=Path('tests/appimage/avis-appimage.c')
CASES=('not-elf type1 type marker truncated no-squash magic version cut metadata '
       'compression parent slash absolute link-out abs-link hardlink size quota '
       'entries depth total missing noexec broken-elf setuid codec').split()
CHANGES=[
    ('marker',r'memcmp(image+8,"AI\2",3) || ',''),
    ('magic','memcmp(s,"hsqs",4) || ',''),
    ('version','le32(s+28)!=4','le32(s+28)==0'),
    ('slash',"!memchr(p,'/',n)","1"),
    ('abs-link','if(!ok) return 0;','if(!ok && !v->size) return 0;'),
    ('total','total>TOTAL','total>4096'),
    ('size','n!=size || ',''),
    ('setuid','v->mode>0777','v->mode>07777'),
    ('noexec','!(v->mode&0100) || ',''),
    ('node-limit','MAX_NODES=31','MAX_NODES=32'),
    ('file-limit','MAX_BODY=2097152','MAX_BODY=2101248'),
    ('output-limit','MAX_OUTPUT=4194304','MAX_OUTPUT=4259840'),
    ('deflate-check','==__builtin_bswap32(le32(p+len-4))','!=0'),
    ('meta-ref','block!=v->child ||','','large.h'),
    ('meta-cut','if(n<=0x8000','if(n==0xa001) n=0x8200; if(n<=0x8000','large.h'),
    ('deflate-code','if(type!=5) return 0;','if(type!=5 && type!=7) return 0;','deflate.h'),
    ('frag-range','le64(fragment)!=at','le64(fragment)>it','large.h'),
    ('xz-check','crc32(out,size)==le32(index-4)','size>0','xz.h'),
    ('valid','if(unlinkat(AT_FDCWD,root,AT_REMOVEDIR))','if(0)')
]


def expected(case,arg=''):
    if case!='valid' and case not in GOOD:
        msg={'codec':b'unsupported SquashFS codec\n','type1':b'Type 1 unsupported\n'}
        return b'',msg.get(case,b'invalid AppImage\n'),1
    return (b'Merhaba\nAPPDIR=tmp/avis-appimage-1-0\n'+(arg.replace(' ','\n').encode()+b'\n' if arg else b''),
            b'',{'42':42,'hata':7,'!':132}.get(arg,0))


def direct(tmp,arg):
    # Independent Linux reference. Read the AppRun block, using host zlib.
    sq=(tmp/'image').read_bytes()[4096:]
    if sq[16]:
        code=direct_fragment(sq)
        n=len(code)
    else:
        ino=struct.unpack_from('<Q',sq,64)[0]+2
        at,_,_,n,packed=struct.unpack_from('<5I',sq,ino+16)
        code=zlib.decompress(sq[at:at+packed])
    require(len(code)==n and code==Path('build/AppRun').read_bytes(),'reference payload')
    root=tmp/'tmp/avis-appimage-1-0'
    root.mkdir()
    app=root/'AppRun'
    app.write_bytes(code)
    app.chmod(0o700)
    try:
        p=sp.run([str(app.relative_to(tmp))]+arg.split(),cwd=tmp,
                 env={'APPDIR':str(root.relative_to(tmp)),'LANG':'C'},capture_output=True,timeout=5)
        return p.stdout,p.stderr,p.returncode if p.returncode>=0 else 128-p.returncode
    finally:
        app.unlink()
        root.rmdir()


def compare(qemu,case,arg='',launcher=LAUNCH):
    large=case in GOOD+BAD
    valid=case=='valid' or case in GOOD
    content=build_large(case) if large else build(case)
    if case in GOOD:
        require(1048576<len(content)<=2097152,case)
        (LAUNCH.parent/(case+'.AppImage')).write_bytes(content)
    with TemporaryDirectory(dir='build') as work:
        root=Path(work)
        image=root/'image'
        image.write_bytes(content)
        (root/'tmp').mkdir()
        want=expected(case,arg)
        for _ in range(2):
            if valid:
                require(direct(root,arg)==want,'direct AppRun')
            linux=sp.run([LAUNCH.resolve(),'image']+arg.split(),
                         cwd=root,capture_output=True,timeout=5)
            out=re.sub(rb'APPDIR=tmp/avis-appimage-[0-9]+-0\n',b'APPDIR=tmp/avis-appimage-1-0\n',linux.stdout)
            require((out,linux.stderr,linux.returncode)==want,f'Linux {case} {linux}')
            require(not list((root/'tmp').iterdir()) and sorted(p.name for p in root.iterdir())==['image','tmp'],
                    'unexpected output')
            require(image.read_bytes()==content,'modified package')
        cmd='avis-run tmp'+(' '+arg if arg else '')
        actual=guest.run(qemu,'avis-kernel',[image,launcher,launcher],cmd,
                         shift=(0 if case in ('file-limit','output-limit') else 2) if large else 5,fd=(1 if valid else 2) if launcher==LAUNCH else 0)
        pattern=rb'APP BEGIN\n'+re.escape(want[0]+want[1])+rb'\nAPP EXIT '+str(want[2]).encode()+rb' REAP [1-9][0-9]* OK\n'
        if not re.fullmatch(b'(?:'+pattern+b'){2}',actual):
            if launcher!=LAUNCH:
                require(actual.count(b'APP BEGIN\n')==2 and actual.count(b' OK\n')==2 and b'APP FAULT' not in actual,repr(actual))
                if case=='valid':
                    require(actual.count(b'APP EXIT 125 ')==2,repr(actual))
                else:
                    require(actual.count(b'invalid AppImage\n')==0,repr(actual))
                    if large:
                        if case in ('node-limit','file-limit','output-limit'):
                            require(actual.count(b'extract error\n\nAPP EXIT 1 ')==2,repr(actual))
                        else:
                            require(actual.count(b'Merhaba\nAPPDIR=tmp/avis-appimage-1-0\n\nAPP EXIT 0 ')==2,repr(actual))
                return 1
            raise RuntimeError((case,arg,want,actual))
        if launcher==LAUNCH:
            print(case,arg,'x2 expected',want,'observed',actual[:95],flush=True)
        return 0


def variant(cc,qemu,change):
    case,old,new,*header=change
    target=SOURCE.with_name(header[0]) if header else SOURCE
    original=target.read_text()
    require(original.count(old)==1,case)
    with TemporaryDirectory(dir='build') as work:
        src=Path(work)/SOURCE.name
        exe=Path(work)/LAUNCH.name
        result=[]
        for code in [original.replace(old,new),original]:
            src.write_text(SOURCE.read_text())
            (Path(work)/target.name).write_text(code)
            sp.run([cc,'-I'+str(SOURCE.parent),'-static','-O1','-no-pie','-fno-pie','-Wl,--build-id=none',src,'-o',exe],
                   timeout=20,check=True)
            if code==original:
                require(exe.read_bytes()==LAUNCH.read_bytes(),'restored executable')
            result.append(compare(qemu,case,launcher=exe))
        require(result==[1,0],f'{case}: {result}')
        print(case,old,'1 -> 0',flush=True)


if __name__=='__main__':
    signal.signal(signal.SIGALRM,apps.timeout)
    resource.setrlimit(resource.RLIMIT_CORE,(0,0))
    cc,qemu=sys.argv[1:]
    for arg in ['','42','hata','!','42 iki uc','a b c d e f g h i j k l m n']:
        compare(qemu,'valid',arg)
    for case in CASES:
        compare(qemu,case)
    compare(qemu,'valid')
    for case in GOOD:
        print(case,len(build_large(case)),'bytes, 31 inodes, chained metadata, AppRun fragment',flush=True)
        compare(qemu,case,'42')
        extracted.verify(qemu,case)
    with TemporaryDirectory(dir='build') as folder:
        path=Path(folder)/'image'
        path.write_bytes(build_large('libc'))
        output=guest.run(qemu,'avis-kernel',[path,LAUNCH,LAUNCH],'avis-run tmp 42',shift=0,fd=1)
        require(re.fullmatch(rb'(APP BEGIN\nMerhaba\n\nAPP EXIT 42 REAP \d+ OK\n){2}',output),repr(output))
        print('Type 2 libc AppRun',Path('build/hello-libc').stat().st_size,'bytes, exit 42 twice',flush=True)
    for case in BAD:
        compare(qemu,case)
    for change in CHANGES:
        variant(cc,qemu,change)
