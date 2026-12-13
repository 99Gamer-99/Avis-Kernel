// Recognize little-endian ELF32/ELF64 headers. This does not load segments.
fn is_elf(data: const u8[:]) -> bool {
    if data.len < 52 { return false; }
    if data[0] != 0x7f || data[1] != 'E' || data[2] != 'L' || data[3] != 'F' {
        return false;
    }
    if data[5] != 1 || data[6] != 1 { return false; }
    if data[4] == 1 { return data[40] == 52 && data[41] == 0; }
    return data[4] == 2 && data.len >= 64 && data[52] == 64 && data[53] == 0;
}
