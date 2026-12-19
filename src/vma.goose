import src.application;

// Each VMA record owns one page. This keeps splitting and replacing ranges
// bounded, including alternating PROT_NONE and unfaultable holes.
let VM_BASE = 0x20000000;
let VM_DIR = VM_BASE >> 21;
let VM_GROUPS = 8;
let VM_PAGES = VM_GROUPS*512;
let DYN_PAGES = 4096;
fn vm_limit() -> i64 { return if pie { DYN_PAGES } else { VM_PAGES }; }
fn vm_bytes() -> i64 { return vm_limit()*PAGE; }
let VM_PT = 154*0x200000;
let VM_LIST = VM_PT+VM_GROUPS*PAGE;
let VM_DATA = VM_LIST+VM_GROUPS*PAGE;
var vm_table: i64;
var groups: i64;
var tables: i64[VM_GROUPS];
var records: i64[VM_GROUPS];

var vm_used: i64;
fn private_pages() -> i64 { return nframes+vm_used+2*groups; }
var vm_broken: bool;
extern fn vm_alias(slot: i64, physical: i64);

fn vm_owns(va: i64) -> bool {
    return va >= VM_BASE && va < VM_BASE+vm_bytes() && pts[va >> 21] == 0;
}

fn vm_leaf(rec: u64) -> u64 {
    let flags = rec & 7;
    if flags == 0 { return 0; }
    var leaf = (rec & ~7) | 5 | (flags & 2);
    if (flags & 4) == 0 { leaf |= (1 as u64) << 63; }
    return leaf;
}

fn vm_source(buf: const u8[:], va: i64) -> i64 {
    if vm_table == 0 { return -1; }
    let slot = (va-VM_BASE)/PAGE;
    if slot >= groups*512 { return -1; }
    let table = tables[slot/512];
    let mask = ~(0x60 as u64);
    let rec = elf64(buf,VM_LIST+8*slot);
    if (rec & 7) == 0 || (elf64(buf,0) & mask) != ((physical(1) as u64) | 7) ||
        (elf64(buf,PAGE) & mask) != ((physical(2) as u64) | 7) ||
        (elf64(buf,2*PAGE+8*(VM_DIR+slot/512)) & mask) != ((table as u64) | 7) ||
        (elf64(buf,VM_PT+8*slot) & mask) != vm_leaf(rec) { return -1; }
    return VM_DATA+slot*PAGE+va%PAGE;
}

extern fn vm_zero(start: u8&);
extern fn vm_clean(start: const u8&) -> u64;

fn vm_wipe(buf: u8[:], at: i64) {
    vm_zero(buf[at]);
}

fn vm_free(buf: u8[:], states: u8[:], slot: i64, physical: i64) {
    let at = VM_PT+slot*PAGE;
    vm_wipe(buf,at);
    if vm_clean(buf[at]) == 0 { vm_broken = true; return; }
    vm_alias(slot,0);
    if !give_page(states,physical) || give_page(states,physical) { vm_broken = true; }
}

fn vm_drop(buf: u8[:], states: u8[:], slot: i64) {
    let rec = elf64(buf,VM_LIST+8*slot);
    if rec == 0 { return; }
    put64(buf,VM_PT+8*slot,0);
    put64(buf,VM_LIST+8*slot,0);
    vm_free(buf,states,slot+2*VM_GROUPS,(rec & ~7) as i64);
    vm_used -= 1;
}

fn shrink_tables(buf: u8[:], states: u8[:], keep: i64) {
    while groups > keep {
        groups -= 1;
        put64(buf,2*PAGE+8*(VM_DIR+groups),0);
        vm_free(buf,states,VM_GROUPS+groups,records[groups]);
        vm_free(buf,states,groups,tables[groups]);
        tables[groups] = 0;
        records[groups] = 0;
    }
    vm_table = tables[0];
}

fn vm_close(buf: u8[:], states: u8[:]) -> bool {
    if vm_used != 0 { for slot in groups*512 { vm_drop(buf,states,slot); } }
    shrink_tables(buf,states,0);
    return !vm_broken && vm_used == 0;
}

// Grow in pairs of one PT and one metadata page. Never replace an ELF PT.
fn vm_begin(buf: u8[:], states: u8[:], end: i64) -> bool {
    let prev = groups;
    while groups*512 < end {
        if groups >= VM_GROUPS || pts[VM_DIR+groups] != 0 {
            shrink_tables(buf,states,prev);
            return false;
        }
        let pt = take_page(states);
        let list = take_page(states);
        if pt == 0 || list == 0 {
            if pt != 0 && !give_page(states,pt) { vm_broken = true; }
            if list != 0 && !give_page(states,list) { vm_broken = true; }
            shrink_tables(buf,states,prev);
            return false;
        }
        tables[groups] = pt;
        records[groups] = list;
        vm_alias(groups,pt);
        vm_alias(VM_GROUPS+groups,list);
        vm_wipe(buf,VM_PT+groups*PAGE);
        vm_wipe(buf,VM_LIST+groups*PAGE);
        put64(buf,2*PAGE+8*(VM_DIR+groups),(pt as u64) | 7);
        groups += 1;
    }
    vm_table = tables[0];
    return true;
}

fn vm_range(buf: u8[:], states: u8[:], va: u64, size: u64, prot: u64, remove: bool) -> i64 {
    if va%PAGE != 0 || size == 0 { return -22; }
    if va < VM_BASE || va >= (VM_BASE+vm_bytes()) as u64 || size > ((VM_BASE+vm_bytes()) as u64)-va ||
       pts[VM_DIR] != 0 { return -1; }
    if !remove && (prot > 7 || (prot & 6) == 6) { return -22; }
    if vm_table == 0 { return -22; }
    let first = ((va as i64)-VM_BASE)/PAGE;
    let pages = ((size as i64)+PAGE-1)/PAGE;
    if first+pages > groups*512 { return -22; }
    for i in pages {
        if elf64(buf,VM_LIST+8*(first+i)) == 0 { return -22; }
    }
    for i in pages {
        let slot = first+i;
        if remove { vm_drop(buf,states,slot); }
        else {
            let newrec = (elf64(buf,VM_LIST+8*slot) & ~7) | prot;
            put64(buf,VM_LIST+8*slot,newrec);
            put64(buf,VM_PT+8*slot,vm_leaf(newrec));
        }
    }
    if vm_used == 0 && !vm_close(buf,states) { return -5; }
    return 0;
}

fn vm_map(buf: u8[:], states: u8[:], va: u64, size: u64, prot: u64,
          flags: u64, fd: u64, offset: u64) -> i64 {
    if size == 0 || offset%PAGE != 0 || offset > ~size ||
        (flags & ~0x100032) != 0 || (flags & 2) == 0 { return -22; }
    if prot > 7 || (prot & 6) == 6 { return -22; }
    if pie && pts[VM_DIR+1] != 0 { return -12; }
    if size > (vm_bytes() as u64) || pts[VM_DIR] != 0 { return -12; }
    let pages = ((size as i64)+PAGE-1)/PAGE;
    var src = 0;
    var left = 0;
    if (flags & 32) == 0 {
        if fd < 3 || fd >= FD_CAP || handles[fd as i64].node == 0 { return -9; }
        if disk_boot { return -19; }
        let file = nodes[handles[fd as i64].node-1];
        if file.kind != 1 && file.kind != 5 { return -19; }
        if offset >= file.size as u64 { return -22; }
        src = fs_start+file.offset+(offset as i64);
        left = file.size-(offset as i64);
        if pages > (left+PAGE-1)/PAGE && !(pie && prot == 1 && offset == 0 && size <= (file.size+16*PAGE) as u64) { return -22; }
    }
    var first = 0;
    if (flags & 0x100010) != 0 {
        if va%PAGE != 0 { return -22; }
        if va < VM_BASE || va > (VM_BASE+vm_bytes()-pages*PAGE) as u64 { return -1; }
        first = ((va as i64)-VM_BASE)/PAGE;
    } else if vm_table != 0 {
        var run = 0;
        for i in vm_limit() {
            if i >= groups*512 || elf64(buf,VM_LIST+8*i) == 0 { run += 1; } else { run = 0; }
            if run == pages { first = i+1-pages; break; }
        }
        if run != pages { return -12; }
    }
    let previous = groups;
    if !vm_begin(buf,states,first+pages) { return -12; }
    var needed = 0;
    for i in pages {
        if elf64(buf,VM_LIST+8*(first+i)) == 0 { needed += 1; }
        else if (flags & 0x100000) != 0 { shrink_tables(buf,states,previous); return -17; }
    }
    if vm_used+needed > vm_limit() || private_pages()+needed > page_cap {
        shrink_tables(buf,states,previous);
        return -12;
    }
    // Bit 3 marks newly reserved frames until the entire range is available.
    // Existing frames are reused only after the last fallible operation.
    for i in pages {
        let slot = first+i;
        if elf64(buf,VM_LIST+8*slot) == 0 {
            let frame = take_page(states);
            if frame == 0 {
                for j in i {
                    if (elf64(buf,VM_LIST+8*(first+j)) & 8) != 0 {
                        put64(buf,VM_LIST+8*(first+j),elf64(buf,VM_LIST+8*(first+j)) & ~8);
                        vm_drop(buf,states,first+j);
                    }
                }
                shrink_tables(buf,states,previous);
                return -12;
            }
            vm_alias(slot+2*VM_GROUPS,frame);
            put64(buf,VM_LIST+8*slot,(frame as u64) | 8);
            vm_used += 1;
        }
    }
    for i in pages {
        let slot = first+i;
        let at = VM_DATA+slot*PAGE;
        vm_wipe(buf,at);
        let read = if left < PAGE { left } else { PAGE };
        for j in read { buf[at+j] = buf[src+j]; }
        src += read;
        left -= read;
        let rec = (elf64(buf,VM_LIST+8*slot) & ~15) | prot;
        put64(buf,VM_LIST+8*slot,rec);
        put64(buf,VM_PT+8*slot,vm_leaf(rec));
    }
    return VM_BASE+first*PAGE;
}
