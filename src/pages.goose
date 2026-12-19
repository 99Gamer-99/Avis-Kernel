// One state byte per physical frame. PD[16..143] can cover 256 MiB
// of metadata (1 TiB physical address space), limited further by CPUID.
let PAGE = 4096;
let LOW_START = 0x500;
let FIRST_PAGE = 512;
let PAGE_LIMIT = 1 << 28;
let FREE_PAGE = 1;
let IN_USE = 2;

// Check before addition or multiplication, including an exact end at UINT64_MAX.
fn valid_span(base: u64, size: u64) -> bool {
    return size > 0 && size <= ~base;
}

fn fits_records(count: i64, width: i64) -> bool {
    return count >= 0 && width > 0 && count <= 0x7fffffffffffffff / width;
}

fn low_range(addr: i64, length: i64, kernel_end: i64) -> bool {
    if addr < LOW_START || addr >= 0x200000 || length <= 0 || length > 0x200000 - addr { return false; }
    return addr + length <= 0x9fc00 || addr >= kernel_end;
}

fn word32(low: const u8[:], at: i64) -> i64 {
    let i = at - LOW_START;
    return low[i] | (low[i+1] as i64) << 8 | (low[i+2] as i64) << 16 | (low[i+3] as i64) << 24;
}

fn word64(low: const u8[:], at: i64) -> u64 {
    return (word32(low, at) as u64) | (word32(low, at+4) as u64) << 32;
}

fn valid_string(low: const u8[:], at: i64, kernel_end: i64) -> bool {
    for i in 4096 {
        if !low_range(at+i, 1, kernel_end) { return false; }
        if low[at+i-LOW_START] == 0 { return true; }
    }
    return false;
}

fn mark_pages(states: u8[:], begin: u64, end: u64, usable: bool) {
    if states.len > PAGE_LIMIT || begin >= end { return; }
    let limit = states.len * PAGE;
    if begin >= limit as u64 { return; }
    let a = begin as i64;
    let b = if end > limit as u64 { limit } else { end as i64 };
    // Usable spans round inward. A reserved byte excludes the entire page.
    let first = if usable { (a + PAGE - 1) / PAGE } else { a / PAGE };
    let last = if usable { b / PAGE } else { (b + PAGE - 1) / PAGE };
    var p = first;
    while p < last {
        states[p] = if usable { FREE_PAGE } else { 0 };
        p += 1;
    }
}

// Check up to three module extents against usable RAM before reserving them.
var module_ram: bool[3];
var meta_base: i64;
var meta_end: i64;
var frame_count: i64;

// Scan down from each usable end, jumping over every conflict. No RAM
// outside the bootstrap window is written until this pass is complete.
fn place_map(low: const u8[:], start: i64, end: i64, mods: i64, count: i64,
             first: i64, last: i64, need: i64) -> i64 {
    var top = last / PAGE * PAGE;
    while top-need >= first && top-need >= FIRST_PAGE*PAGE {
        let bottom = top-need;
        var next = top;
        var at = start;
        while at < end {
            let lo = word64(low,at+4);
            if word32(low,at+20) != 1 && lo < next as u64 &&
               lo+word64(low,at+12) > bottom as u64 {
                next = lo as i64;
            }
            at += word32(low,at)+4;
        }
        for i in count {
            let lo = word32(low,mods+i*16);
            let hi = word32(low,mods+i*16+4);
            if hi > lo && lo < next && hi > bottom { next = lo; }
        }
        if next == top { return bottom; }
        top = next / PAGE * PAGE;
    }
    return 0;
}

fn plan_pages(low: const u8[:], info: i64, kernel_end: i64, width: i64) -> bool {
    if low.len != 0x200000 - LOW_START || width < 32 || width > 52 ||
       kernel_end < 0x100000 || kernel_end > 0x200000 || !low_range(info, 68, kernel_end) {
        return false;
    }
    let flags = word32(low, info);
    // This loader profile has no symbol, drive, APM, VBE or framebuffer tables.
    if (flags & 64) == 0 || (flags & ~0x24f) != 0 { return false; }
    if (flags & 4) != 0 && !valid_string(low, word32(low, info + 16), kernel_end) { return false; }
    if (flags & 512) != 0 && !valid_string(low, word32(low, info + 64), kernel_end) { return false; }
    let length = word32(low, info+44);
    let start = word32(low, info+48);
    if !low_range(start, length, kernel_end) { return false; }
    let end = start + length;
    var pos = start;
    var high = 0;
    while pos < end {
        if end-pos < 24 { return false; }
        let bytes = word32(low,pos)+4;
        if bytes < 24 || bytes > end-pos { return false; }
        let base = word64(low,pos+4);
        let size = word64(low,pos+12);
        let kind = word32(low,pos+20);
        if kind == 0 || !valid_span(base,size) { return false; }
        if kind == 1 {
            let stop = base+size;
            if stop > PAGE_LIMIT*PAGE || stop > ((1 as u64) << width) { return false; }
            if stop > high as u64 { high = stop as i64; }
        }
        pos += bytes;
    }
    let count = if (flags & 8) != 0 { word32(low,info+20) } else { 0 };
    let mods = word32(low,info+24);
    if count > 0 && (!fits_records(count,16) || !low_range(mods,count*16,kernel_end)) { return false; }
    for i in count {
        let cmd = word32(low,mods+i*16+8);
        if cmd != 0 && !valid_string(low,cmd,kernel_end) { return false; }
    }
    frame_count = high / PAGE;
    if frame_count <= FIRST_PAGE { return false; }
    let pages = (frame_count+PAGE-1)/PAGE;
    let need = (pages+(pages+511)/512)*PAGE;
    meta_base = 0;
    pos = start;
    while pos < end {
        if word32(low,pos+20) == 1 {
            let lo = word64(low,pos+4) as i64;
            let hi = lo + (word64(low,pos+12) as i64);
            let base = place_map(low,start,end,mods,count,lo,hi,need);
            if base > meta_base { meta_base = base; }
        }
        pos += word32(low,pos)+4;
    }
    meta_end = meta_base+need;
    return meta_base != 0;
}

fn map_pages(low: const u8[:], info: i64, kernel_end: i64, states: u8[:]) -> bool {
    if states.len == 0 || states.len != frame_count { return false; }
    let flags = word32(low,info);
    let start = word32(low,info+48);
    let end = start+word32(low,info+44);
    for i in states.len { states[i] = 0; }
    // Reserved regions win regardless of the order of records.
    for pass in 2 {
        var pos = start;
        while pos < end {
            if end - pos < 24 { return false; }
            let bytes = word32(low, pos) + 4;
            if bytes < 24 || bytes > end - pos { return false; }
            let base = word64(low, pos+4);
            let size = word64(low, pos+12);
            let kind = word32(low, pos+20);
            if kind == 0 || !valid_span(base, size) { return false; }
            if (kind == 1) == (pass == 0) { mark_pages(states, base, base + size, kind == 1); }
            pos += bytes;
        }
    }
    // Low firmware, kernel, stacks, page tables, loader tables and strings.
    if (flags & 8) != 0 {
        let count = word32(low, info+20);
        let mods = word32(low, info+24);
        if !fits_records(count, 16) { return false; }
        if count > 0 && !low_range(mods, count*16, kernel_end) { return false; }
        for i in count {
            let at = mods + i*16;
            let base = word32(low, at);
            let stop = word32(low, at+4);
            let cmd = word32(low, at+8);
            if i < module_ram.len && base >= kernel_end && stop > base && stop <= states.len*PAGE {
                var ok = true;
                var page = base / PAGE;
                while page * PAGE < stop {
                    if states[page] != FREE_PAGE { ok = false; break; }
                    page += 1;
                }
                module_ram[i] = ok;
            }
            if cmd != 0 && !valid_string(low, cmd, kernel_end) { return false; }
            // A bogus end must not reserve the rest of RAM and starve the
            // next module. Never dereference a descriptor that failed above.
            if base >= kernel_end && (stop <= 0x2400000 || (flags & 4) == 0) {
                mark_pages(states, base as u64, stop as u64, false);
            }
        }
    }
    mark_pages(states,meta_base as u64,meta_end as u64,false);
    for p in FIRST_PAGE { states[p] = 0; }
    return true;
}

var cursor: i64;

fn take_page(states: u8[:]) -> i64 {
    if cursor < 0 || states.len > PAGE_LIMIT { return 0; }
    while cursor < states.len {
        let p = cursor;
        cursor += 1;
        if states[p] == FREE_PAGE {
            states[p] = IN_USE;
            return p * PAGE;
        }
    }
    return 0;
}

fn give_page(states: u8[:], addr: i64) -> bool {
    if addr < FIRST_PAGE * PAGE || addr % PAGE != 0 || states.len > PAGE_LIMIT { return false; }
    let p = addr / PAGE;
    if p >= states.len || states[p] != IN_USE { return false; }
    states[p] = FREE_PAGE;
    if p < cursor { cursor = p; }
    return true;
}

fn exercise_pages(states: u8[:]) -> i64 {
    cursor = 0;
    var count = 0;
    var prev = 0;
    loop {
        let addr = take_page(states);
        if addr == 0 { break; }
        if addr <= prev || addr < FIRST_PAGE * PAGE || addr % PAGE != 0 { return -1; }
        prev = addr;
        count += 1;
    }
    if count == 0 || take_page(states) != 0 || give_page(states, prev+1) ||
       give_page(states, PAGE) || give_page(states, states.len*PAGE) ||
       !give_page(states, prev) || give_page(states, prev) || take_page(states) != prev ||
       take_page(states) != 0 { return -1; }
    for p in states.len {
        if states[p] == IN_USE && !give_page(states, p*PAGE) { return -1; }
    }
    return count;
}
