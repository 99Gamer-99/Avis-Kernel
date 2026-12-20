"""Turn GNU ld's static ELF64 fixups into a bounded boot-time table."""
from pathlib import Path
import struct
import subprocess
import sys


def require(ok, message):
    if not ok:
        raise ValueError(message)


def pack(path):
    raw = bytearray(path.read_bytes())
    symbols = {name:int(address,16) for address,kind,name in
               map(str.split,subprocess.check_output(['nm',path],text=True).splitlines())}
    start, end = symbols['image_start'], symbols['load_end']
    limit = symbols['resident_end']
    entry = symbols['_start']
    table = symbols['slide_table']
    require(start <= symbols['relocate'] < entry < start+4096, 'trampoline page')
    require(limit+64*4096 == symbols['bss_end'] <= 0x200000, 'slide space')
    require(symbols['ro_start'] <= table <= symbols['rw_start']-4096, 'table window')
    require(not any(raw[table-start:table-start+4096]), 'table not empty')
    shoff = struct.unpack_from('<Q',raw,40)[0]
    stride, count = struct.unpack_from('<HH',raw,58)
    require(stride == 64 and shoff+count*stride <= len(raw), 'section headers')
    sections = list(struct.iter_unpack('<II4QII2Q',raw[shoff:shoff+count*stride]))
    records = []
    for _,kind,_,_,off,size,link,info,_,step in sections:
        if kind not in (4,9) or not sections[info][2]&2:
            continue
        require(kind == 4 and step == 24 and off+size <= len(raw), 'expected RELA')
        symtab = sections[link]
        require(symtab[1]==2 and symtab[9]==24,'expected symtab')
        for site, key, addend in struct.iter_unpack('<QQq', raw[off:off+size]):
            if site < entry:  # Original Multiboot header and fixed entry stub.
                continue
            which, code = key>>32, key&0xffffffff
            require((which+1)*24 <= symtab[5],'symbol index')
            target = struct.unpack_from('<Q',raw,symtab[4]+which*24+8)[0]
            if code in (2,4):  # R_X86_64_PC32, PLT32
                require(start <= target <= limit,'relative reference to fixed address')
                continue
            require(code in (1,10,11),f'unhandled relocation {code}')
            if target in (symbols['bss_end'],symbols['proc_store'],symbols['page_state']):
                continue  # Physical reservation end and fixed supervisor windows.
            width = 8 if code==1 else 4
            require(start <= target <= limit and entry <= site <= end-width,'absolute fixup')
            require(not (table-width < site < table+4096),'table overlap')
            value = int.from_bytes(raw[site-start:site-start+width],'little')
            require(value == (target+addend) % (1 << (width*8)), 'unexpected linked value')
            require(width == 4 or value+64*4096 <= 0xffffffff,'64-bit carry')
            records.append(site)
    records.sort()
    require(0 < len(records) <= 1023, 'relocation count')
    require(all(b>=a+4 for a,b in zip(records,records[1:])), 'overlapping fixups')
    struct.pack_into('<I',raw,table-start,len(records))
    for i,site in enumerate(records,1):
        struct.pack_into('<I',raw,table-start+4*i,site)
    return raw


if __name__=='__main__':
    Path(sys.argv[2]).write_bytes(pack(Path(sys.argv[1])))
