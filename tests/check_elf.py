"""Check the actual link layout used by the Multiboot loader."""
import struct
import subprocess
import sys
from pathlib import Path

path = sys.argv[1]
image = Path(path).read_bytes()


def check(condition, message):
    if not condition:
        raise SystemExit(message)


check(image.startswith(b"\x7fELF\x02\x01\x01"), "Expected little-endian ELF64")
kind, machine, version, entry, phoff = struct.unpack_from("<HHIQQ", image, 16)
check((kind, machine, version) == (2, 62, 1), "Expected x86-64 ET_EXEC")
stride, count = struct.unpack_from("<HH", image, 54)
check(stride == 56 and count == 2, "Expected two ELF program headers")
rx, rw = [struct.unpack_from("<II6Q", image, phoff + i * stride) for i in range(count)]
check(rx[:3] == (1, 5, 0) and rw[:2] == (1, 6), "Expected static RX and RW loads")
check(not subprocess.check_output(["nm", "-u", path]), "Unresolved symbols")
for _, _, offset, va, pa, filesz, memsz, _ in (rx, rw):
    check(va == pa == rx[3] + offset, "Non-contiguous file mapping")
    check(filesz <= memsz and offset + filesz <= len(image), "Invalid ELF load sizes")
check(rx[3] <= entry < rx[3] + rx[5] <= rw[3], "Bad entry or overlapping segments")

pos = image.find(struct.pack("<I", 0x1BADB002), 0, 8192)
check(pos >= 0 and pos % 4 == 0 and pos + 32 <= min(8192, rx[5]), "Bad Multiboot position")
magic, flags, checksum, header, start, end, bss, target = struct.unpack_from("<8I", image, pos)
check((magic + flags + checksum) % (1 << 32) == 0, "Bad Multiboot checksum")
check(flags == 0x10000 and header == start + pos, "Bad Multiboot address fields")
check(start == rx[3] and target == entry, "Multiboot and ELF entry mismatch")
check(end == rw[3] + rw[5] and bss == rw[3] + rw[6] <= 0x200000, "Bad BSS range")
print(f"ELF64, Multiboot v1, entry {entry:#x}, {len(image)} bytes, static link OK")
