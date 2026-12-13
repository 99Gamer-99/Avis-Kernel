// Offsets are relative to the aligned boot pool. No free list during init.
struct Arena {
    capacity: i64,
    used: i64 = 0
}

fn reserve(a: Arena&, bytes: i64) -> i64 {
    if bytes <= 0 || a.used < 0 || a.used > a.capacity { return -1; }
    let padding = (16 - a.used % 16) % 16;
    if bytes > a.capacity - a.used - padding { return -1; }
    let offset = a.used + padding;
    a.used = offset + bytes;
    return offset;
}
