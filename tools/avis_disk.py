"""Inspect offline Avis images or publish a new AD03 beside an untouched source."""
import argparse
from dataclasses import dataclass
import json
import os
from pathlib import Path
import stat
import struct
import tempfile
import zlib

BLOCK = 512
META = 33 * BLOCK
MAX_SECTORS = 0x0fffffff


class Invalid(ValueError):
    pass


def check(ok, reason):
    if not ok:
        raise Invalid(reason)


def at(file, offset, size):
    file.seek(offset)
    payload = file.read(size)
    check(len(payload) == size, 'short read')
    return payload


def number(buf, offset, width=8):
    return int.from_bytes(buf[offset:offset+width], 'little')


def crc(buf):
    return zlib.crc32(buf[36:], zlib.crc32(buf[:32]))


@dataclass(frozen=True)
class Entry:
    prefix: bytes
    size: int
    # Retain bodies only during legacy conversion, never buffer a large AD03.
    body: bytes


def scan(file, version, bank, sectors, capture):
    count = 8 if version == 1 else 33
    start = bank * sectors * BLOCK
    data = at(file, start, (289 if version == 2 else count) * BLOCK)
    magic = f'AD0{version}'
    check(data[:7] == magic.encode()+bytes([version,count,0]), 'signature')
    check(struct.unpack_from('<HHH', data, 8) == (493,1000,1000), 'root')
    bits = data[7]
    generation = 0
    if version != 1:
        check(crc(data) == number(data,32,4), 'metadata CRC')
        generation = number(data,24)
        bits = number(data,16,5)
        check(data[7] == 0 and bits < 1 << 33, 'bitmap')
    if version == 3:
        check(number(data,40) == sectors and generation > 0, 'geometry or generation')
    check(bits & 1, 'root bit')
    slot_size = 448 if version == 1 else 4096
    cursor = 33
    entries = {}
    names = set()
    for i in range(1,count):
        k = i * BLOCK
        node = data[k:k+BLOCK]
        kind, parent, width = node[:3]
        check(bool(bits & (1 << i)) == bool(kind), 'allocation')
        if not kind:
            check(not any(node), 'unused inode')
            continue
        check(kind <= 3 and parent < count and 1 <= width <= 48, 'inode')
        check(number(node,6,2) <= 511 and node[12:14] == bytes([i,1]), 'mode or identity')
        name = node[16:16+width]
        check(name not in (b'.',b'..') and b'/' not in name and 0 not in name, 'name')
        check((parent,name) not in names, 'duplicate')
        names.add((parent,name))
        size = number(node,64) if version == 3 else number(node,4,2)
        check(kind != 2 or size == 0, 'directory')
        check(kind != 3 or 0 < size <= 1024, 'link length')
        body = b''
        if version == 3:
            check(number(node,72) == cursor and size <= (sectors-cursor)*BLOCK, 'extent')
            left = (size+511)//512 * BLOCK
            checksum = 0
            while left:
                part = at(file,start+cursor*BLOCK,min(left,65536))
                checksum = zlib.crc32(part,checksum)
                if kind == 3 or capture:
                    body += part[:max(0,size-len(body))]
                cursor += len(part)//BLOCK
                left -= len(part)
            check(checksum == number(node,80,4), 'payload CRC')
        else:
            check(size <= slot_size, 'legacy length')
            begin = k+64
            if version == 2:
                sector = 33+8*(i-1)
                check(struct.unpack_from('<8H',node,64) == tuple(range(sector,sector+8)), 'vector')
                begin = sector * BLOCK
            body = data[begin:begin+size]
        check(kind != 3 or 0 not in body, 'link target')
        # Preserve raw name bytes, permissions, owner, parent and inode number.
        entries[i] = Entry(node[:4]+bytes(2)+node[6:64],size,body)
    for i, entry in entries.items():
        parent = entry.prefix[1]
        seen = {i}
        while parent:
            check(parent not in seen and parent in entries and entries[parent].prefix[0] == 2, 'parent')
            seen.add(parent)
            parent = entries[parent].prefix[1]
    capacity = (sectors-33)*BLOCK if version == 3 else (count-1)*slot_size
    used = (cursor-33)*BLOCK if version == 3 else len(entries)*slot_size
    report = dict(format=magic, bank=bank, generation=generation, objects=len(entries),
                  files=sum(e.prefix[0] == 1 for e in entries.values()),
                  free_slots=count-1-len(entries), data_bytes=sum(e.size for e in entries.values()),
                  used_bytes=used, free_bytes=capacity-used, capacity_bytes=capacity)
    return report,entries


def inspect(file, capture=False):
    info = os.fstat(file.fileno())
    check(stat.S_ISREG(info.st_mode), 'regular file required')
    sectors, rem = divmod(info.st_size,BLOCK)
    check(not rem and 8 <= sectors <= MAX_SECTORS, 'device length')
    if sectors <= 578:
        try:
            status,nodes = scan(file,1,0,8,False)
        except Invalid:
            if sectors != 578:
                raise
        else:
            status.update(integrity='structure-only',banks=['no-crc'])
            return status,nodes
    version = 2 if sectors == 578 else 3
    length = sectors//2
    good, states = [], []
    for bank in (0,1):
        try:
            good.append(scan(file,version,bank,length,capture))
            states.append('ok')
        except Invalid as exc:
            head = at(file,bank*length*BLOCK,META)
            states.append('empty' if not any(head) else 'invalid '+str(exc))
    check(good, 'no valid bank: '+str(states))
    if len(good) == 2 and good[0][0]['generation'] == good[1][0]['generation']:
        # AD02 seals the entire bank. Only the used prefix belongs to AD03.
        span = length*BLOCK if version == 2 else META+good[0][0]['used_bytes']
        for pos in range(0, span, 65536):
            size = min(65536, span-pos)
            check(at(file,pos,size) == at(file,length*BLOCK+pos,size),
                  'conflicting '+good[0][0]['format']+' generations')
    status,nodes = max(good,key=lambda pair: (pair[0]['generation'],pair[0]['bank']))
    status.update(banks=states,integrity='recovered' if any(s.startswith('invalid') for s in states) else 'ok')
    return status,nodes


def snapshot(entries, length, generation):
    data = bytearray(META)
    bits = 1 + sum(1 << i for i in entries)
    struct.pack_into('<4s4B3H2xQQ8xQ',data,0,b'AD03',3,33,0,0,493,1000,1000,bits,generation,length)
    for i,entry in sorted(entries.items()):
        k = i*BLOCK
        data[k:k+64] = entry.prefix
        payload = entry.body + bytes(-entry.size % BLOCK)
        struct.pack_into('<QQI',data,k+64,entry.size,len(data)//BLOCK,zlib.crc32(payload))
        data.extend(payload)
    check(len(data) <= length*BLOCK,'target full')
    struct.pack_into('<I',data,32,crc(data[:META]))
    return data


def convert(source, target, sectors):
    check(578 < sectors <= MAX_SECTORS, 'AD03 target sectors')
    with source.open('rb') as file:
        before,entries = inspect(file)
    check(before['format'] != 'AD03','already AD03')
    length = sectors//2
    # No rename-overwrite. A concurrent publisher wins without losing its file.
    with tempfile.NamedTemporaryFile(dir=target.parent, prefix='.avis-') as temp:
        temp.truncate(sectors*BLOCK)
        for bank in (0,1):
            temp.seek(bank*length*BLOCK)
            temp.write(snapshot(entries,length,bank+1))
        temp.flush()
        os.fsync(temp.fileno())
        for bank in (0,1):
            state,copy = scan(temp,3,bank,length,True)
            check(copy == entries and state['generation'] == bank+1,'readback mismatch')
        os.link(temp.name,target)
    directory = os.open(target.parent,os.O_DIRECTORY)
    try:
        os.fsync(directory)
    finally:
        os.close(directory)
    return dict(source=before, target=str(target), format='AD03', sectors=sectors)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    cmds = parser.add_subparsers(dest='command',required=True)
    for name in ('status','convert'):
        cmd = cmds.add_parser(name)
        cmd.add_argument('image',type=Path)
    cmd.add_argument('target',type=Path)
    cmd.add_argument('--sectors',type=int,default=16384,help='target size in 512-byte sectors')
    args = parser.parse_args()
    try:
        if args.command == 'status':
            with args.image.open('rb') as file:
                report = inspect(file)[0]
        else:
            report = convert(args.image,args.target,args.sectors)
    except (OSError, Invalid) as exc:
        print(json.dumps(dict(error=str(exc),integrity='invalid' if isinstance(exc,Invalid) else 'I/O error')))
        return 1
    print(json.dumps(report,sort_keys=True))
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
