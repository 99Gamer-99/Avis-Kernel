"""Check the actual link layout used by the Multiboot loader."""
import struct
import subprocess
import sys
from pathlib import Path

SHF_WRITE, SHF_ALLOC, SHF_EXECINSTR = 1, 2, 4
SHT_STRTAB, SHT_NOBITS = 3, 8
SECTION = struct.Struct("<II4QII2Q")

path = sys.argv[1]
image = Path(path).read_bytes()


def check(condition, message):
    if not condition:
        raise SystemExit(message)


def check_sections(image, shoff, rx, rw, entry):
    stride, count, names_index = struct.unpack_from("<HHH", image, 58)
    check(stride == SECTION.size and 0 < names_index < count and
          64 <= shoff and shoff + count * stride <= len(image), "Invalid section header table")
    headers = list(SECTION.iter_unpack(image[shoff:shoff + count * stride]))
    _, kind, _, _, start, size, *_ = headers[names_index]
    check(kind == SHT_STRTAB and start + size <= len(image), "Invalid section name table")
    names = image[start:start + size]

    # Do not let missing headers or cleared SHF_ALLOC bits hide a required section.
    required = {".multiboot", ".text", ".rodata", ".data", ".bss"}
    for index, kind, flags, addr, offset, size, *_ in headers:
        if not flags & SHF_ALLOC:
            continue
        end = names.find(b"\0", index)
        check(end >= 0, "Invalid section name")
        name = names[index:end].decode("ascii", errors="replace")
        if name in required:
            check(size and (kind == SHT_NOBITS) == (name == ".bss"), f"Invalid {name} section")
            required.remove(name)
        # kernel.ld puts writable sections in RW and the others in RX.
        _, _, file_start, va, _, filesz, memsz, _ = rw if flags & SHF_WRITE else rx
        check(va <= addr and addr + size <= va + memsz, f"{name} outside PT_LOAD memory range")
        if kind == SHT_NOBITS:
            check(addr >= va + filesz, f"{name} overlaps file-backed memory")
        else:
            check(file_start <= offset and offset + size <= file_start + filesz,
                  f"{name} outside PT_LOAD file range")
            check(addr - va == offset - file_start, f"{name} PT_LOAD mapping mismatch")
        if name == ".text":
            check(flags & SHF_EXECINSTR and addr <= entry < addr + size, "Bad .text entry")
    check(not required, f"Missing allocated sections: {sorted(required)}")


check(len(image) >= 64 and image.startswith(b"\x7fELF\x02\x01\x01"), "Expected little-endian ELF64")
kind, machine, version, entry, phoff, shoff = struct.unpack_from("<HHIQQQ", image, 16)
check((kind, machine, version) == (2, 62, 1), "Expected x86-64 ET_EXEC")
ehsize = struct.unpack_from("<H", image, 52)[0]
check(ehsize == 64, "Expected a 64-byte ELF header")
stride, count = struct.unpack_from("<HH", image, 54)
check(stride == 56 and count == 2, "Expected two ELF program headers")
check(64 <= phoff and phoff + count * stride <= len(image), "Invalid program header table")
rx, rw = [struct.unpack_from("<II6Q", image, phoff + i * stride) for i in range(count)]
check(rx[:3] == (1, 5, 0) and rw[:2] == (1, 6), "Expected static RX and RW loads")
for _, _, offset, va, pa, filesz, memsz, align in (rx, rw):
    if align > 1:
        check(align & (align - 1) == 0, "Invalid PT_LOAD alignment")
        check(va % align == offset % align, "Incongruent PT_LOAD alignment")
    check(va == pa == rx[3] + offset, "Non-contiguous file mapping")
    check(filesz <= memsz and offset + filesz <= len(image), "Invalid ELF load sizes")
check(rx[3] <= entry < rx[3] + rx[5] <= rw[3], "Bad entry or overlapping segments")
check(rx[3] + rx[6] <= rw[3], "Segments overlap in memory")
check_sections(image, shoff, rx, rw, entry)

pos = image.find(struct.pack("<I", 0x1BADB002), 0, 8192)
check(pos >= 0 and pos % 4 == 0 and pos + 32 <= min(8192, rx[5]), "Bad Multiboot position")
magic, flags, checksum, header, start, end, bss, target = struct.unpack_from("<8I", image, pos)
check((magic + flags + checksum) % (1 << 32) == 0, "Bad Multiboot checksum")
check(flags == 0x10000 and header == start + pos, "Bad Multiboot address fields")
check(start == rx[3] and target == entry, "Multiboot and ELF entry mismatch")
check(end == rw[3] + rw[5] and bss == rw[3] + rw[6] <= 0x200000, "Bad BSS range")
check(not subprocess.check_output(["nm", "-u", path]), "Unresolved symbols")
print(f"ELF64, Multiboot v1, entry {entry:#x}, {len(image)} bytes, static link OK")
