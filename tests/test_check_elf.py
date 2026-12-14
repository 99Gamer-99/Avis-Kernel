"""Exercise the ELF checker against copies of the linked kernel."""
import struct
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory


def main(kernel):
    image = Path(kernel).read_bytes()
    checker = Path(__file__).with_name("check_elf.py")
    entry, phoff, shoff = struct.unpack_from("<QQQ", image, 24)
    stride, _, shstride, shnum = struct.unpack_from("<4H", image, 54)
    # Locate the section starting at _start without assuming a section index.
    text = next(pos for pos in range(shoff, shoff + shstride * shnum, shstride)
                if struct.unpack_from("<Q", image, pos + 16)[0] == entry)
    text_offset = struct.unpack_from("<Q", image, text + 24)[0]
    rx_address = struct.unpack_from("<Q", image, phoff + 16)[0]
    rw_address = struct.unpack_from("<Q", image, phoff + stride + 16)[0]
    rx_filesz = struct.unpack_from("<Q", image, phoff + 32)[0]
    rw_filesz, rw_memsz = struct.unpack_from("<QQ", image, phoff + stride + 32)
    rx_memsz = phoff + 40
    adjacent_size = rw_address - rx_address
    cases = [
        ("zero ELF header size", "<H", 52, 0, "Expected a 64-byte ELF header"),
        ("adjacent segments", "<Q", rx_memsz, adjacent_size, ""),
        ("one-byte overlap", "<Q", rx_memsz, adjacent_size + 1, "Segments overlap in memory"),
        ("missing section headers", "<H", 60, 0, "Invalid section header table"),
        ("truncated section table", "<Q", 40, len(image) - 1, "Invalid section header table"),
        ("unallocated code", "<Q", text + 8, 4, "Missing allocated sections: ['.text']"),
        ("shifted code", "<Q", text + 24, text_offset + 1, ".text PT_LOAD mapping mismatch"),
        ("code in wrong load", "<Q", text + 16, rw_address, ".text outside PT_LOAD memory range"),
        ("only first entry byte", "<Q", phoff + 32, entry - rx_address + 1,
         ".text outside PT_LOAD file range"),
        ("short RX", "<Q", phoff + 32, rx_filesz - 1, ".rodata outside PT_LOAD file range"),
        ("short RW", "<Q", phoff + stride + 32, rw_filesz - 1, ".data outside PT_LOAD file range"),
        ("short BSS", "<Q", phoff + stride + 40, rw_memsz - 1, ".bss outside PT_LOAD memory range"),
    ]
    for label, header in (("RX", phoff), ("RW", phoff + stride)):
        for align, error in ((0, ""), (1, ""), (3, "Invalid PT_LOAD alignment"),
                             (0x200000, "Incongruent PT_LOAD alignment")):
            cases.append((f"{label} alignment {align:#x}", "<Q", header + 48, align, error))

    with TemporaryDirectory() as work:
        fixture = Path(work) / "avis-kernel"
        for name, fmt, offset, value, expected_error in cases:
            candidate = bytearray(image)
            struct.pack_into(fmt, candidate, offset, value)
            fixture.write_bytes(candidate)
            result = subprocess.run(
                [sys.executable, str(checker), str(fixture)],
                capture_output=True,
                text=True,
            )
            if result.returncode != int(bool(expected_error)) or result.stderr.strip() != expected_error:
                raise SystemExit(f"{name}: checker exited {result.returncode}: {result.stderr.strip()}")

    print(f"ELF checker: {len(cases)} header, segment, section and alignment cases OK")


if __name__ == "__main__":
    main(sys.argv[1])
