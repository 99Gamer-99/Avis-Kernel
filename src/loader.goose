// ET_EXEC and explicitly selected ET_DYN profile. No pointers are derived from the file before validation.
import src.pages;

let MAX_PH = 32;
// Bound file bytes and rounded LOAD pages independently (including BSS).
let MAX_FILE = 16*1048576;
let MAX_LOAD_PAGES = MAX_FILE / PAGE;
let STACK_PAGES = 16;
let HEAP_PAGES = 64;
let USER_BASE = 0x400000;
let LOAD_END = 0x3fe00000;
let USER_TOP = 0x40000000;
var STACK_END: u64;
var STACK_BASE: i64;
let VM_GROUPS = 8;
var VM_BASE: i64;
var VM_DIR: i64;
let HEADER_PAGE = LOAD_END;
// Three upper levels, ten PTs, one optional PHDR copy and all leaves.
// Sparse layouts spending extra PTs must also fit this budget.
let INITIAL_FRAMES = 3 + 10 + 1 + STACK_PAGES + MAX_LOAD_PAGES;
let MAX_FRAMES = INITIAL_FRAMES + HEAP_PAGES;
var heap_base: i64;
var heap_end: i64;

struct Load {
    base: i64 = 0,
    pages: i64 = 0,
    va: i64 = 0,
    offset: i64 = 0,
    size: i64 = 0,
    flags: i64 = 0,
    memory: i64 = 0
}
var loads: Load[MAX_PH];
var load_count: i64;
var image_pc: u64;
var phdr_va: i64;
var phoff: i64;
var phnum: i64;

fn elf16(file: const u8[:], at: i64) -> i64 {
    return file[at] | (file[at+1] as i64) << 8;
}
fn elf32(file: const u8[:], at: i64) -> i64 {
    return word32(file, at + LOW_START);
}
fn elf64(file: const u8[:], at: i64) -> u64 {
    return word64(file, at + LOW_START);
}

// Each rejection has a stable public number. Never print addresses or file data.
fn validate_image(file: const u8[:]) -> i64 {
    load_count = 0;
    heap_base = 0;
    return parse_part(file,0);
}

var PIE_BASE: u64;
var LD_BASE: u64;
var ld_header: i64;
var ld_index: i64;
var ld_src: i64;
var ld_pc: u64;

// Append only validated segments. Disjoint ranges leave room for brk and mmap.
fn parse_part(file: const u8[:], bias: u64) -> i64 {
    let first_load = load_count;
    let streamed = stream_boot && first_load == 0;
    let span = if streamed { MAX_FILE as u64 } else { 0x200000 };
    let fixed = stream_boot && pie && bias == 0 && first_load == 0;
    var dyn = false;
    var tls = 0;
    var relro = 0;
    phdr_va = 0;
    if file.len < 64 { return 1; }
    if elf32(file, 0) != 0x464c457f { return 2; }
    if file[4] != 2 { return 3; }
    if file[5] != 1 { return 4; }
    if file[6] != 1 { return 5; }
    if elf32(file, 20) != 1 { return 6; }
    let kind = elf16(file, 16);
    if kind == 3 && bias == 0 { return 7; }
    if kind == 1 { return 8; }
    let allowed = if bias == 0 { 2 } else { 3 };
    if kind != allowed { return 9; }
    if elf16(file, 18) != 62 { return 10; }
    if elf16(file, 52) != 64 { return 11; }
    if elf16(file, 54) != 56 { return 12; }
    image_pc = elf64(file, 24);
    if image_pc > ~bias { return 48; }
    image_pc += bias;
    let table = elf64(file, 32);
    phnum = elf16(file, 56);
    if phnum == 0 || phnum > MAX_PH { return 13; }
    let bytes = phnum * 56;
    if !valid_span(table, bytes as u64) { return 14; }
    if table < 64 || table + (bytes as u64) > file.len as u64 { return 15; }
    phoff = table as i64;
    // Only the main PIE can name an interpreter.
    for i in phnum {
        if elf32(file, phoff+i*56) != 3 { continue; }
        if (bias == 0 && !fixed) || bias != PIE_BASE || ld_header != 0 { return 16; }
        ld_header = phoff+i*56;
    }
    var executable = false;
    var entry_ok = false;
    var total = 0;
    var zero_pages = 0;
    for i in phnum {
        let h = phoff + i * 56;
        let tag = elf32(file, h);
        let flags = elf32(file, h+4);
        if tag == 2 && ((bias == 0 && !fixed) || dyn) { return 17; }
        if tag == 2 { dyn = true; }
        if tag == 0x6474e551 && (flags & 1) != 0 { return 18; }
        if tag == 7 {
            if tls != 0 || elf64(file, h+40) == 0 { return 19; }
            tls = h;
        }
        if tag == 0x6474e552 {
            if relro != 0 { return 42; }
            relro = h;
        }
        if tag != 1 { continue; }
        let offset = elf64(file, h+8);
        let raw = elf64(file,h+16);
        if raw > ~bias { return 48; }
        let va = raw+bias;
        let size = elf64(file, h+32);
        let mem = elf64(file, h+40);
        let alignment = elf64(file, h+48);
        if bias != 0 && (raw >= span || mem > span-raw || alignment > PAGE) { return 48; }
        if fixed && (raw >= 0x10000000 || mem > 0x10000000-raw) { return 48; }
        if size > mem { return 20; }
        if size > ~offset { return 21; }
        if offset + size > file.len as u64 { return 22; }
        if mem > ~va { return 23; }
        if va < USER_BASE || va >= LOAD_END || va + mem > LOAD_END { return 24; }
        if alignment == 0 || (alignment & (alignment - 1)) != 0 { return 25; }
        if va % alignment != offset % alignment { return 26; }
        if (flags & 3) == 3 { return 27; }
        // x86 cannot express execute-only or write-only ordinary user pages.
        if (flags & 4) == 0 || (flags & ~7) != 0 { return 28; }
        if mem == 0 { continue; }
        let addr = va as i64;
        let start = addr / PAGE * PAGE;
        let stop = (addr + (mem as i64) + PAGE - 1) / PAGE * PAGE;
        for j in load_count {
            if start < loads[j].base + loads[j].pages*PAGE && loads[j].base < stop { return 29; }
        }
        let n = (stop - start) / PAGE;
        // Only a console PIE gets a separate BSS allowance. A page with
        // even one file byte stays under the regular file-backed limit.
        var counted = n;
        if !streamed && console_boot && bias == PIE_BASE && flags == 6 {
            counted = if size == 0 { 0 } else { (addr-start+(size as i64)+PAGE-1)/PAGE };
            zero_pages += n-counted;
            if zero_pages > 256 {
                // A separate allowance, reported as the same aggregate page error.
                return 30;
            }
        }
        let limit = if bias == 0 || streamed { MAX_LOAD_PAGES } else { 256 };
        if counted > limit-total { return 30; }
        total += counted;
        if (flags & 1) != 0 {
            executable = true;
            if image_pc >= va && image_pc < va + mem { entry_ok = true; }
        }
        if offset <= table && offset + size >= table + (bytes as u64) {
            phdr_va = addr + phoff - (offset as i64);
        }
        if load_count >= MAX_PH { return 50; }
        loads[load_count] = Load { start, n, addr, offset as i64, size as i64, flags, mem as i64 };
        if stop > heap_base { heap_base = stop; }
        load_count += 1;
    }
    if !executable { return 31; }
    if !entry_ok { return 32; }
    if (bias != 0 || fixed) && (!dyn || phdr_va == 0) { return 48; }
    if tls != 0 {
        let n = elf64(file, tls+32);
        let m = elf64(file, tls+40);
        let off = elf64(file, tls+8);
        let raw = elf64(file, tls+16);
        if raw > ~bias { return 48; }
        let va = raw+bias;
        let a = elf64(file, tls+48);
        if n > m { return 36; }
        if off > file.len as u64 || n > (file.len as u64) - off { return 37; }
        if va < USER_BASE || va >= LOAD_END || m > LOAD_END - va { return 38; }
        if a == 0 || a > PAGE || (a & (a - 1)) != 0 || va % a != off % a { return 39; }
        if !within_load(va, m, off, n, true,first_load) { return 40; }
    }
    if relro != 0 {
        let raw = elf64(file, relro+16);
        if raw > ~bias { return 48; }
        let va = raw+bias;
        let size = elf64(file, relro+40);
        if va < USER_BASE || va >= LOAD_END || size == 0 || size > LOAD_END - va { return 41; }
        if !within_load(va, size, 0, 0, false,first_load) { return 43; }
    }
    heap_end = heap_base;
    return 0;
}

// Check the actual memory extent, not the padding of its last page.
// TLS initialized bytes must refer to the very same bytes in the load.
fn within_load(va: u64, mem: u64, off: u64, size: u64, tls: bool, start: i64) -> bool {
    for i in load_count {
        if i < start { continue; }
        let s = loads[i];
        if va < s.va as u64 || va + mem > (s.va + s.memory) as u64 { continue; }
        if !tls { return (s.flags & 2) != 0; }
        let delta = va - (s.va as u64);
        if off == (s.offset as u64) + delta && delta + size <= s.size as u64 { return true; }
    }
    return false;
}
