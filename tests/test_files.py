"""Each variant must fail a named runtime assertion. Rebuild the original and rerun."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from tempfile import TemporaryDirectory
import re
import subprocess as sp
import sys
import signal

import apps
import fileio
import volumes
import security
import guest
import struct

CASES = [
    ('path', 'return -36;\n}', 'return -2;\n}', 20),
    ('links', 'if links > 40 { return -40; }', 'if links > 40 { return -2; }', 18),
    ('EMFILE', '    return -24;', '    return -23;', 34),
    ('table', 'for i in FD_CAP {\n        if i >= 3', 'for i in FD_CAP-1 {\n        if i >= 3', 33),
    ('copy', 'if copy_out(buf,b,storage_ro[start..start+count]) != 0 { return -14; }',
     'if copy_out(buf,b,storage_ro[start..start+count]) != 0 { return 0; }', 10),
    ('offset', 'handles[i].pos += count;', 'handles[i].pos = 0;', 4),
    ('overflow', 'delta > 0x7ffffffffffffffe-base', 'delta > 0x7fffffffffffffff-base', 30),
    ('EOF', 'if c == 0 || h.pos >= n.size { return 0; }',
     'if c == 0 { return 0; } if h.pos >= n.size { return -22; }', 7),
    ('flags', '(flags & ~0x90000)', '(flags & ~0x40090000)', 29),
    ('stat', 'put64(fields,48,n.size as u64);','put64(fields,48,0);',12),
    ('close', 'handles[i] = Handle { .. }; return 0;', 'return 0;',15),
    ('release','for i in FD_CAP { handles[i] = Handle { .. }; }','',1),
]


def verify(goose,qemu,case):
    name,old,new,step=case
    path='src/files.goose'
    with TemporaryDirectory() as tmp:
        root=Path(tmp)
        security.copy_sources(root)
        original=(root/path).read_bytes()
        security.edit(root,(path,old,new))
        for broken in (True,False):
            if not broken:
                (root/path).write_bytes(original)
            sp.run(['make','-s','GOOSE='+goose],cwd=root,check=True,timeout=40)
            kernel=root/'avis-kernel'
            if not broken and kernel.read_bytes()!=Path('avis-kernel').read_bytes():
                raise RuntimeError('different rebuild')
            p=sp.run([sys.executable,'-B',__file__,'probe',qemu,kernel,name],
                     capture_output=True,text=True,timeout=44)
            expected=[0,step] if name=='release' else [step,step]
            if p.returncode!=int(broken) or p.stdout.strip()!=str(expected if broken else [0,0]):
                raise RuntimeError((name,p.returncode,p.stdout,p.stderr))
        return f'{name} | step {step} | 1 -> 0'


# Corrupt independent metadata fields. A valid queue must never run on rejection.
BAD={
    'magic':(0,0,'elf32(data,0) != 0x53465641','false'),
    'version':(4,2,'elf32(data,4) != 1','false'),
    'kind':(16,4,'kind > 3','kind > 4'),
    'parent':(92,1,'nodes[parent].kind != 2','false'),
    'slash':(28,b'/','part[j] == \'/\'','false'),
    'NUL':(28,b'\x00','part[j] == 0','false'),
    'dir-size':(16,2,'kind == 2 && size != 0','false'),
    'link-NUL':(-1,b'\x00','data[offset+j] == 0','false'),
    'duplicate':(108,b'lineX','lookup(data,parent,part,i+1) >= 0','false'),
    'trailing':(-4,None,'offset != data.len','false')
}


def reject(qemu,kernel,name):
    data=bytearray(fileio.IMAGE.read_bytes())
    if name in BAD:
        pos,value,*_=BAD[name]
        if value is None:
            data.append(0)
        elif isinstance(value,bytes):
            if pos<0: pos+=len(data)
            data[pos:pos+len(value)]=value
            if name=='duplicate': struct.pack_into('<I',data,100,4)
        else:
            struct.pack_into('<I',data,pos,value)
    elif name=='short': data=data[:11]
    elif name=='cap': data+=bytes(256*4096)
    elif name=='cut': data.pop()
    else:
        pos,value={'count':(8,8),'width':(20,65),'zero':(20,0),
                   'data':(24,0xffffffff),'future':(12,1),'empty-link':(424,0)}[name]
        struct.pack_into('<I',data,pos,value)
    with TemporaryDirectory(dir='build') as tmp:
        path=Path(tmp)/'image'
        path.write_bytes(data)
        out=guest.run(qemu,kernel,[path,'build/hello-static'],'avis-run fs line')
    return out==(b'ELF REJECT 33\n' if name=='cap' else b'AVFS REJECT\n')


if __name__=='__main__':
    if sys.argv[1]=='probe':
        signal.signal(signal.SIGALRM,apps.timeout)
        name=sys.argv[4]
        if name in BAD:
            valid=reject(*sys.argv[2:4],name)
            print([0,0] if valid else [1,1])
            sys.exit(int(not valid))
        raw=fileio.RAW
        data=fileio.guest(*sys.argv[2:4],[raw,raw],'profile')[0]
        codes=[int(x) for x in re.findall(rb'\nAPP EXIT (\d+) REAP \d+ OK\n',data)]
        print(codes)
        sys.exit(int(codes!=[0,0]))
    fileio.fixture()
    goose,qemu=sys.argv[1:]
    volumes.test(goose,qemu)
    for name in [*BAD,'short','cap','cut','count','width','zero','data','future','empty-link']:
        apps.require(reject(sys.argv[2],'avis-kernel',name),name)
        print(name,'ELF REJECT 33' if name=='cap' else 'AVFS REJECT',flush=True)
    CASES.extend((name,old,new,1) for name,(_,_,old,new) in BAD.items())
    with ThreadPoolExecutor(3) as pool:
        for row in pool.map(lambda c: verify(*sys.argv[1:],c),CASES):
            print(row,flush=True)
