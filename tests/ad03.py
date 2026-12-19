"""Build a fresh pair of AD03 banks. Input file names are relative to root."""
from pathlib import Path
import struct
import zlib

BLOCK = 512
META = 33*BLOCK


def seal(bank):
    struct.pack_into('<I',bank,32,zlib.crc32(bank[:32]+bank[36:META]))
    return bank


def snapshot(sectors, files, generation=1):
    if not 289 < sectors <= 0x07ffffff or len(files)>32:
        raise ValueError('AD03 geometry')
    bank = bytearray(META)
    struct.pack_into('<4s4B3H2xQQ8xQ',bank,0,b'AD03',3,33,0,0,493,1000,1000,
                     (1<<(len(files)+1))-1,generation,sectors)
    for i,(name,body) in enumerate(files.items(),1):
        label = name.encode()
        if not 1<=len(label)<=48 or b'/' in label or b'\0' in label or name in ('.','..'):
            raise ValueError('AD03 name')
        content = body+bytes(-len(body)%BLOCK)
        struct.pack_into('<3Bx5H2x48sQQI',bank,i*BLOCK,1,0,len(label),0,0o755,1000,
                         1000,256+i,label,len(body),len(bank)//BLOCK,zlib.crc32(content))
        bank.extend(content)
    if len(bank)>sectors*BLOCK:
        raise ValueError('AD03 full')
    return seal(bank)


def create(path, sectors, files, generation=1):
    bank = snapshot(sectors,files,generation)
    with path.open('xb') as out:
        out.write(bank)
        out.truncate(2*sectors*BLOCK)


if __name__=='__main__':
    # Never overwrite a user's existing volume.
    create(Path('build/ad03.img'),8192,{})
