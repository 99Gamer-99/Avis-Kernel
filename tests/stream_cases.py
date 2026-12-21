"""Independent test inputs. Use the installed seq and guest Bash."""
from pathlib import Path
from struct import pack, unpack_from
import lzma
import sys
import zlib
from compression import zstd


def image(codec, bits, *, mode=0o755, corrupt=False, large=False, fragment=False, link=None, script=None):
    app = Path('/usr/bin/seq').read_bytes() if script is None else script
    stub = bytearray(Path('build/hello-static').read_bytes())
    stub[8:11] = b'AI\x02'
    off = unpack_from('<Q', stub, 40)[0] + 64 * unpack_from('<H', stub, 60)[0]
    assert off == len(stub)
    width = 1 << bits

    def compress(b):
        if codec == 4:
            return lzma.compress(b, preset=1)
        return (zstd.compress if codec == 6 else zlib.compress)(b)

    def meta(b):
        assert 0 < len(b) <= 8192
        c = compress(b)
        if len(c) >= len(b):
            return pack('<H', len(b) | 32768) + b
        return pack('<H', len(c)) + c

    def header(kind, index, rights):
        return pack('<4HII', kind, rights, 0, 0, 0, index)

    data = bytearray()
    sizes = bytearray()
    extra = b''
    if large:
        # 20 MiB of data in a second, named inode BEFORE AppRun.
        count = (20 << 20) // width
        data.extend(bytes(range(256)) * (count * width // 256))
        extra = header(2, 2, 0o444) + pack('<4I', 96, 0xffffffff, 0, len(data))
        extra += pack('<I', 0x1000000 | width) * count
    start = 96 + len(data)
    frag_meta = b''
    for pos in range(0, len(app), width):
        part = app[pos:pos + width]
        tail = fragment and len(part) < width
        if tail:
            part = b'prefix' + part
        c = compress(part)
        field = len(c)
        if field >= len(part):
            field = 0x1000000 | len(part)
            c = part
        if tail:
            frag_meta = meta(pack('<QII', 96 + len(data), field, 0))
        else:
            sizes.extend(pack('<I', field))
        data.extend(c)
    if corrupt:
        data[start - 96] ^= 0xff
    frag = 0 if fragment else 0xffffffff
    regular = header(2, 1, mode) + pack('<4I', start, frag, 6 if fragment else 0, len(app))
    regular += sizes
    directory = pack('<3I', int(large), 0, 1) + pack('<HhHH', 0, 0, 2, 5) + b'AppRun'
    if large:
        directory += pack('<HhHH', len(regular), 1, 2, 3) + b'data'
    index = 2 + int(large)
    sub = b''
    if link is not None:
        assert not large
        extra = header(3, 2, 0o777) + pack('<II', 1, len(link)) + link
        index = 4
        sub = pack('<3I', 0, 0, 1) + pack('<HhHH', 0, 0, 2, 2) + b'seq'
        directory = pack('<3I', 1, 0, 2) + pack('<HhHH', len(regular), 0, 3, 5) + b'AppRun'
        directory += pack('<HhHH', len(regular)+len(extra), 1, 1, 2) + b'bin'
        extra += header(1, 3, 0o755) + pack('<IIHHI', 0, 2, len(sub)+3, len(directory), index)
    root = header(1, index, 0o755) + pack('<IIHHI', 0, 2+int(bool(sub)), len(directory)+3, 0, index+1)
    inodes = meta(regular + extra + root)
    dirs = meta(directory+sub)
    absent = (1 << 64) - 1
    it = 96 + len(data)
    dt = it + len(inodes)
    ft = dt + len(dirs) + len(frag_meta)
    frag_index = pack('<Q', ft - len(frag_meta)) if fragment else b''
    ids = meta(pack('<I', 1000))
    id_table = ft + len(frag_index) + len(ids)
    flags = 0x200 | (0 if fragment else 0x10)
    sb = pack('<5I6H8Q', 0x73717368, index, 0, width, int(fragment), codec, bits, flags,
              1, 4, 0, len(regular)+len(extra), id_table+8, id_table, absent,
              it, dt, ft if fragment else absent, absent)
    return stub + sb + data + inodes + dirs + frag_meta + frag_index + ids + pack('<Q', ft+len(frag_index))


def create(work):
    for name, codec, bits, opts in [
        ('large', 6, 17, dict(large=True)),
        ('zlib', 1, 12, {}),
        ('xz', 4, 16, dict(fragment=True)),
        ('linked', 6, 17, dict(link=b'./bin/seq')),
        ('badlink', 6, 17, dict(link=b'../bin/seq')),
        ('script', 6, 12, dict(script=b'#!/usr/bin/env bash\n#'+b'x'*4400+
                            b'\n(printf "%s %s %s %s\\n" "$0" "$APPIMAGE" "$1" "$3")\n')),
        ('badscript', 1, 12, dict(script=b'#!/bin/bash\nexit 0\0\n')),
        ('noexec', 6, 17, dict(mode=0o644)),
        ('corrupt', 6, 17, dict(corrupt=True)),
    ]:
        (work / name).write_bytes(image(codec, bits, **opts))
    (work / 'truncated').write_bytes(image(6, 17)[:-1])
    with (work / 'sparse').open('xb') as f:
        f.write(Path('/usr/bin/seq').read_bytes())
        f.seek((1 << 32) + 503)
        f.write(b'AVIS-EOF-TEST\n')
    # Move the complete section table and the filesystem above 4 GiB.
    # A loader that truncates offsets to 32 bits will read a hole.
    wide = bytearray(image(6, 17))
    old = unpack_from('<Q', wide, 40)[0]
    new = (1 << 32) + old
    wide[40:48] = pack('<Q', new)
    with (work / 'wide').open('xb') as f:
        f.write(wide[:old])
        f.seek(new)
        f.write(wide[old:])
    (work / 'empty').touch(exist_ok=False)


if __name__ == '__main__':
    create(Path(sys.argv[1]))
