"""Deterministic ISO 9660 with a BIOS no-emulation El Torito catalog."""
from pathlib import Path
from struct import pack, pack_into, unpack_from

SECTOR=2048
def blocks(n):
    return (n+SECTOR-1)//SECTOR

def both(fmt,n):
    return pack('<'+fmt,n)+pack('>'+fmt,n)

def record(name,lba,size,flags=0):
    n=33+len(name)+(len(name)%2==0)
    return (bytes([n,0])+both('I',lba)+both('I',size)+bytes([126,1,1,0,0,0,0,flags,0,0])+
            both('H',1)+bytes([len(name)])+name).ljust(n,b'\0')

def image(boot,kernel,app):
    count=blocks(len(kernel))+blocks(len(app))
    if not app or count>192 or len(boot)!=512 or boot[510:]!=b'\x55\xaa':
        raise ValueError('CD extent')
    off=kernel[:8192].find(pack('<I',0x1badb002))
    if off<0 or off%4: raise ValueError('Multiboot')
    magic,flags,check,hdr,start,end,bss,entry=unpack_from('<8I',kernel,off)
    if ((magic+flags+check)&0xffffffff or flags!=65536 or hdr!=start+off or start!=0x100000
        or not start<=entry<end<=start+len(kernel) or not end<=bss<=0x200000):
        raise ValueError('load addresses')
    boot=bytearray(boot)
    pack_into('<6I',boot,480,count,end-start,bss,entry,0x10000+blocks(len(kernel))*SECTOR,len(app))
    total=24+count
    data=bytearray(total*SECTOR)
    def put(lba,payload):
        off=lba*SECTOR
        data[off:off+len(payload)]=payload
    for lba,typ in ((16,1),(17,0),(18,255)):
        put(lba,bytes([typ])+b'CD001\x01')
    p=memoryview(data)[16*SECTOR:17*SECTOR]
    p[8:72]=b'AVIS'.ljust(32)+b'AVIS_KERNEL'.ljust(32)
    p[80:88]=both('I',total)
    p[120:140]=both('H',1)*2+both('H',SECTOR)+both('I',10)
    pack_into('<I',p,140,19)
    pack_into('>I',p,148,20)
    root=record(b'\0',21,SECTOR,2)
    p[156:190]=root
    p[190:813]=b' '*623
    p[813:881]=(b'2026010100000000\0')*4
    p[881]=1
    pack_into('<32s32sI',data,17*SECTOR+7,b'EL TORITO SPECIFICATION',b'',22)
    for lba,endian in [(19,'<'),(20,'>')]:
        put(lba,pack(endian+'BBIHBx',1,0,21,1,0))
    put(21,root+record(b'\1',21,SECTOR,2)+record(b'BOOT.CAT;1',22,SECTOR)+
        record(b'BOOT.BIN;1',23,512)+record(b'AVIS.ELF;1',24,len(kernel))+
        record(b'HELLO.ELF;1',24+blocks(len(kernel)),len(app)))
    cat=bytearray(64)
    cat[0]=1
    cat[30:32]=b'\x55\xaa'
    pack_into('<H',cat,28,(-sum(unpack_from('<16H',cat)))&65535)
    pack_into('<BBHBBHI',cat,32,0x88,0,0,0,0,4,23)
    put(22,cat)
    put(23,boot)
    put(24,kernel)
    put(24+blocks(len(kernel)),app)
    return data

if __name__=='__main__':
    args=[Path(x).read_bytes() for x in ['build/cdboot.bin','avis-kernel','build/hello-static']]
    Path('build/avis.iso').write_bytes(image(*args))
