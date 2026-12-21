"""Build the guest volume from local, unmodified tools. Never launch the input."""
from pathlib import Path
import struct
import subprocess
import sys

def prepare(src, dest):
    if not src.is_file() or not dest.is_dir():
        raise ValueError("Expected a regular input file and a private build directory")
    length = src.stat().st_size
    sectors = max(8, (length + 511) // 512)
    if sectors > 0x0fffffff:
        raise ValueError("Input exceeds ATA LBA28 capacity")
    disk = dest / 'data.img'
    with disk.open('xb'):
        pass
    subprocess.run(['cp', '--reflink=auto', '--sparse=always', '--', str(src), str(disk)], check=True)
    with disk.open('r+b') as f:
        if disk.stat().st_size != length:
            raise ValueError("Source length changed")
        f.truncate(sectors * 512)
    records = [(0, 1, 'input', struct.pack('<Q', length)), (0, 2, 'lib64', b''),
               (0, 2, 'usr', b''), (3, 2, 'lib', b''), (0, 3, 'lib', b'usr/lib'),
               (2, 5, 'ld-linux-x86-64.so.2', Path('/lib64/ld-linux-x86-64.so.2').read_bytes())]
    with disk.open('rb') as f:
        image = f.read(11)[8:] == b'AI\x02'
    libraries = ['libreadline.so.8', 'libncursesw.so.6']
    if image:
        libraries += ['libzstd.so.1', 'libz.so.1', 'liblzma.so.5']
        records.append((0, 5, 'bash', Path('/usr/bin/bash').read_bytes()))
    records.append((0, 5, 'avis-sh', Path('build/avis-sh').read_bytes()))
    for name in ['libc.so.6', *libraries]:
        records.append((4, 1, name, (Path('/usr/lib') / name).read_bytes()))
    for name in ['wc', 'stty', 'tail']:
        records.append((0, 5, name, (Path('/usr/bin') / name).read_bytes()))
    records.append((0, 5, 'paket', Path('build/avis-paket' if image else 'build/avis-elf').read_bytes()))
    with (dest / 'root.avfs').open('xb') as f:
        f.write(struct.pack('<4sII', b'AVFS', 1, len(records)))
        for parent, kind, name, data in records:
            f.write(struct.pack('<4I64s', parent, kind, len(name), len(data), name.encode()))
        for _, _, _, data in records:
            f.write(data)
        if f.tell() > 16 * 1024**2:
            raise ValueError("The local runtime volume is too large for AVFS")

if __name__ == '__main__':
    prepare(Path(sys.argv[1]), Path(sys.argv[2]))
