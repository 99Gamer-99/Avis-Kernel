"""Build the project's own narrow SquashFS v4 profile. No third-party payload."""
from pathlib import Path
from struct import pack, unpack_from
import zlib


def program(code):
    header=pack('<16sHHIQQQI6H',b'\x7fELF\x02\x01\x01',2,62,1,0x400078,64,0,0,
                64,56,1,0,0,0)
    length=len(code)+120
    return header+pack('<II6Q',1,5,0,0x400000,0x400000,length,length,4096)+code


def meta(data):
    assert 0<len(data)<8192
    return pack('<H',len(data)|0x8000)+data


def build(case='valid'):
    app=program(Path('build/app-code').read_bytes())
    helper=program(b'\x31\xff\xb8\x3c\0\0\0\x0f\x05')
    if case=='broken-elf':
        app=b'bad'
    if case=='total': helper=helper.ljust(400,b'X')
    names=[b'AppRun',b'bin',b'info',b'link',b'helper']
    names[0]={'missing':b'NoExec','absolute':b'/escape','parent':b'..'}.get(case,names[0])
    if case=='slash': names[4]=b'child/missing'
    target={'link-out':b'../outside','abs-link':b'/outside'}.get(case,b'info')
    blocks=bytearray()
    ino=bytearray()
    dirs=bytearray()
    offsets=[]
    def inode(kind,mode):
        offsets.append(len(ino))
        ino.extend(pack('<4HII',kind,mode,0,0,0,len(offsets)))
    def file(body,mode):
        inode(2,mode)
        codec=zlib.compressobj(9,zlib.DEFLATED,15,8,zlib.Z_FIXED)
        data=codec.compress(body)+codec.flush()
        size=len(body)
        if not blocks:
            if case=='size': size+=1
            if case=='quota': size=449
            if case=='compression': data=data[:-1]+bytes([data[-1]^1])
        ino.extend(pack('<5I',96+len(blocks),0xffffffff,0,size,len(data)))
        blocks.extend(data)
    def directory(indices,types,parent,links):
        start=len(dirs)
        dirs.extend(pack('<3I',len(indices)-1,0,1))
        for i,kind in zip(indices,types):
            index=0 if case=='hardlink' and i==2 else i
            name=names[i]
            dirs.extend(pack('<HhHH',offsets[index],index,kind,len(name)-1)+name)
        inode(1,0o755)
        ino.extend(pack('<IIHHI',0,links,len(dirs)-start+3,start,parent))
    file(app,{'noexec':0o644,'setuid':0o4755}.get(case,0o755))
    inode(1,0o755)  # reserve space for bin
    ino.extend(bytes(16))
    file(b'a'*400 if case=='total' else b'avis\n',0o644)
    inode(3,0o777)
    ino.extend(pack('<II',1,len(target))+target)
    file(helper,0o755)
    directory([4],[2],6,2)
    saved=offsets.pop()
    ino[offsets[1]+16:offsets[1]+32]=ino[saved+16:saved+32]
    del ino[saved:]
    directory([0,1,2,3],[2,1,2,3],7,3)
    it=96+len(blocks)
    dt=it+2+len(ino)
    idblock=dt+2+len(dirs)
    idtable=idblock+6
    absent=(1<<64)-1
    sb=pack('<5I6H8Q',0x73717368,6,0,4096,0,1,12,0xa11,1,4,0,offsets[-1],
            idtable+8,idtable,absent,it,dt,absent,absent)
    body=sb+blocks+meta(ino)+meta(dirs)+meta(pack('<I',1000))+pack('<Q',idblock)
    outer=bytearray(helper.ljust(4096,b'\0')+body)
    outer[8:11]=b'AI\x02'
    if case=='truncated': return outer[:30]
    if case=='no-squash': return outer[:4096]
    if case=='cut': return outer[:-3]
    changes={'not-elf':(0,0),'type1':(10,1),'type':(10,3),'magic':(4096,0),
             'version':(4096+28,5),'metadata':(4096+it+1,0),'entries':(4096+4,65),
             'depth':(4096+dt+2,15),'codec':(4096+20,4),'marker':(8,0)}
    if case in changes:
        i,c=changes[case]
        outer[i]=c
    return outer


if __name__=='__main__':
    root=Path('build')
    image=build()
    (root/'image').write_bytes(image)
    app=root/'AppRun'
    app.write_bytes(program((root/'app-code').read_bytes()))
    app.chmod(0o755)
    print('Type 2',len(image),'SquashFS',len(image)-4096,'AppRun',app.stat().st_size)
