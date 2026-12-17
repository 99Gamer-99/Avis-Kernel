// i8042 in BIOS translated set 1 mode. Consume break codes and E0 pairs.
// Keep one byte for newline even when the keyboard line is full.
extern fn ps2_next() -> i64;
fn read_keys(buf: u8[:], address: u64, length: u64) -> i64 {
    if length == 0 { return 0; }
    let limit = if length < 80 { length as i64 } else { 80 };
    if !user_span(buf,address,limit as u64,true) { return -14; }
    let ascii = "  1234567890-=  qwertyuiop[]  asdfghjkl;'` \\zxcvbnm,./";
    var line: u8[80] = [0;80];
    var count = 0;
    var extended = false;
    for trial in 512 {
        let sc = ps2_next();
        if sc < 0 { continue; }
        if extended { extended = false; continue; }
        if sc == 224 { extended = true; continue; }
        if sc == 14 {
            if count > 0 { count -= 1; line[count] = 0; }
        } else if sc == 28 {
            line[count] = 10;
            for j in count+1 {
                let dest = copy_source(buf,(address as i64)+j);
                if dest < 0 { return -14; }
                buf[dest] = line[j];
            }
            return count+1;
        } else if count+1 < limit {
            if sc == 57 { line[count] = 32; count += 1; }
            else if sc < ascii.len && ascii[sc] != 32 {
                line[count] = ascii[sc];
                count += 1;
            }
        }
    }
    return -11;
}
