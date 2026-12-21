"""Two independently checked AD02 generations on an isolated IDE image."""
from pathlib import Path
import errno, re, signal, struct, subprocess, sys, zlib
from tempfile import TemporaryDirectory
import apps, guest, variants
from apps import require

BANK=289*512
def seal(b):
    struct.pack_into('<I',b,32,zlib.crc32(b[:32]+b[36:]))
    return b

def seed():
    b=bytearray(BANK)
    struct.pack_into('<4s4B3H2xQQ',b,0,b'AD02',2,33,0,0,493,1000,1000,0xffffffff,1)
    tiny=Path('build/tiny').read_bytes()
    require(0<len(tiny)<=4096,'exec fixture size')
    for i in range(1,32):
        name=f'f{i-1:02}'.encode() if i<31 else b'tiny'
        body=b'' if i<31 else tiny
        start=33+8*(i-1)
        struct.pack_into('<3Bx5H2x48s8H',b,i*512,1,0,len(name),len(body),0o755,1000,1000,
                         256+i,name,*range(start,start+8))
        b[start*512:start*512+len(body)]=body
    return seal(b)+bytes(BANK)

def boot(q,k,p,read=True):
    return guest.run(q,k,['build/disk-wide'],'avis-run disk'+(' read' if read else ''),
                     ['-drive',f'file={p},format=raw,if=ide'],shift=0)

def ok(out,text):
    return bool(re.fullmatch(rb'APP BEGIN\n'+text+rb'\nAPP EXIT 0 REAP \d+ OK\n',out))

def probe(q,k,case):
    with TemporaryDirectory(dir='build') as tmp:
        p=Path(tmp)/'wide.img'
        p.write_bytes(seed())
        out=boot(q,k,p,False)
        if not ok(out,b'Merhaba'):
            m=re.fullmatch(rb'APP BEGIN\n\nAPP EXIT (\d+) REAP \d+ OK\n',out)
            require(m is not None,repr(out))
            return 'wide '+m[1].decode()
        data=p.read_bytes()
        a,b=bytearray(data[:BANK]),bytearray(data[BANK:])
        require([struct.unpack_from('<Q',x,24)[0] for x in [a,b]]==[3,2] and
                all(x==seal(x.copy()) for x in (a,b)),'generation/CRC')
        require(a[-4096:]==bytes((17*i+(i>>8))%256 for i in range(4096)),'payload')
        if not ok(boot(q,k,p),b'Merhaba'): return 'version'
        if case in ('','ad02-conflict'):
            p.write_bytes(a+a)
            require(ok(boot(q,k,p),b'Merhaba') and p.read_bytes()==a+a,'identical AD02')
            other=b.copy()
            struct.pack_into('<Q',other,24,3)
            conflict=a+seal(other)
            p.write_bytes(conflict)
            out=boot(q,k,p,False)
            if ok(out,b'Merhaba'): return 'conflict accepted'
            require(b'openat(f00) errno=5\n' in out and p.read_bytes()==conflict,'AD02 conflict')
        # Interrupted write: new header with half of last block from previous commit.
        torn=a.copy()
        torn[-2048:]=b[-2048:]
        p.write_bytes(torn+b)
        if not ok(boot(q,k,p),b'old'): return 'crc'
        if case in ('','prefix'):
            torn[:6]=b'AD01\x01\x08'
            p.write_bytes(torn+b)
            if not ok(boot(q,k,p),b'old'): return 'prefix'
        struct.pack_into('<H',a,32*512+78,289)
        p.write_bytes(seal(a)+b)
        if not ok(boot(q,k,p),b'old'): return 'indirect'
        invalid=bytes(2*BANK)
        p.write_bytes(invalid)
        out=boot(q,k,p)
        require(p.read_bytes()==invalid,'invalid banks modified')
        m=re.fullmatch(rb'APP BEGIN\nopenat\(f00\) errno=(\d+)\n\nAPP EXIT 1 REAP \d+ OK\n',out)
        require(m is not None,'expected first open failure: '+repr(out))
        observed=int(m[1])
        if observed!=errno.EIO:
            return f'openat(f00) errno={observed}, expected EIO={errno.EIO}'
        return 'OK'

S='src/disk.goose'
CASES=[
    ('both-invalid',S,'if !disk_mount(data) { return -5; }',
     'if !disk_mount(data) { return -2; }','openat(f00) errno=2, expected EIO=5'),
    ('capacity',S,'id == disk_count() { return -28;','id == disk_count() { return -5;','wide 5'),
    ('length',S,'c > (disk_room()-pos) as u64 { return -27;','c > (disk_room()-pos) as u64 { return -22;','wide 4'),
    ('prefix',S,'data[5] == 8)) && disk_valid(data) {\n        return true;',
     'data[5] == 8)) {\n        return disk_valid(data);','prefix'),
    ('crc',S,'elf32(data,32) == crc(data) && ','(elf32(data,32) == crc(data) || extended) && ','crc'),
    ('version',S,'ver > elf64(data,24)','ver < elf64(data,24)','version'),
    ('ad02-conflict',S,'if a && b && ver == elf64(data,24)','if false','conflict accepted'),
    ('indirect',S,'elf16(data,k+64+2*j) != 33+(i-1)*8+j','j < 7 && elf16(data,k+64+2*j) != 33+(i-1)*8+j','indirect'),
    ('exec-disk','src/process.goose','n.kind != 1 || !allowed(storage_ro,id,1)','n.kind != 1 || !allowed(storage_ro,id,2) || disk_boot','wide 9')
]
if __name__=='__main__':
    signal.signal(signal.SIGALRM,apps.timeout)
    if sys.argv[1]=='probe':
        verdict=probe(*sys.argv[2:])
        print(verdict)
        sys.exit(int(verdict!='OK'))
    goose,qemu=sys.argv[1:]
    r=subprocess.run(['build/tiny'],capture_output=True,check=True)
    require((r.stdout,r.stderr)==(b'Merhaba',b''),'Linux disk target')
    verdict=probe(qemu,'avis-kernel','')
    require(verdict=='OK','AD02: '+verdict)
    print('AD02 32 objects, 4096 bytes, disk exec Linux = Avis, torn CRC and bad indirect -> old, both bad -> openat(f00) EIO=5, unchanged',flush=True)
    import powercut
    powercut.check(qemu,seed,BANK,seal,boot,ok)
    variants.run(goose,qemu,__file__,CASES)
