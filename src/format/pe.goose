// e_lfanew is a little-endian file offset, not a fixed position after MZ.
fn is_pe(data: const u8[:]) -> bool {
    if data.len < 64 || data[0] != 'M' || data[1] != 'Z' { return false; }
    let pe = data[60] | (data[61] as i64) << 8
           | (data[62] as i64) << 16 | (data[63] as i64) << 24;
    if pe < 64 || pe > data.len - 26 { return false; }
    if data[pe] != 'P' || data[pe + 1] != 'E' || data[pe + 2] != 0 || data[pe + 3] != 0 {
        return false;
    }
    let size = data[pe + 20] | (data[pe + 21] as i64) << 8;
    if size < 2 || size > data.len - pe - 24 { return false; }
    // Optional header magic 0x10b (PE32) or 0x20b (PE32+).
    return data[pe + 24] == 0x0b && (data[pe + 25] == 1 || data[pe + 25] == 2);
}
