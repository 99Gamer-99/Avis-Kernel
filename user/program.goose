import elfstream;

// First calculate the header extent, then read the table. Unusual table
// locations never cause a read beyond the bytes available on disk.
export fn package(args: i64) -> i64 {
    let error = open_input(args);
    if error != 0 { return error; }
    var head: u8[64] = [0;64];
    if !read_at(0,head) { return 5; }
    let off = le(head,32,8);
    let count = le(head,56,2);
    if off < 64 || count == 0 || count > 32 || off > IMAGE-56*count ||
       off > length-56*count { return 8; }
    return -(off+56*count);
}

export fn workspace(tmp: u8[:], old: u8[:]) -> i64 {
    if !read_at(0,tmp) { return 5; }
    if old.len == 0 {
        let n = needed(tmp,length);
        if n < 0 || n > IMAGE { return 8; }
        return -n;
    }
    return launch(tmp,vector);
}
