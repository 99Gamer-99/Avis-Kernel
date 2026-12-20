// Opt-in x86-64 PE32+ profile, one fixed-base console program. Descriptors
// reference RVAs only; all file offsets are derived from validated sections.
import src.format.pe;
// ABI of the current image. The process switch saves it alongside stdio.
let EXEC_WIN = 0x415b;
var win_image: bool;
let WIN_SHIM = 0x500000;
var win_iat: i64;
var win_slots: i64[3];
extern fn win_copy(target: u8&);

fn win_offset(rva: i64, len: i64) -> i64 {
    for i in load_count {
        let s = loads[i];
        let delta = rva-(s.base-USER_BASE);
        if s.flags == 4 && delta >= 0 && delta+len <= s.size {
            return s.offset+delta;
        }
    }
    return -1;
}

fn win_name(file: const u8[:], rva: i64, name: const u8[:]) -> bool {
    let pos = win_offset(rva,name.len+1);
    if pos < 0 { return false; }
    for j in name.len { if file[pos+j] != name[j] { return false; } }
    return file[pos+name.len] == 0;
}

fn win_imports(file: const u8[:], opt: i64) -> bool {
    // Exactly one library plus a null descriptor. Never load a DLL.
    let desc = win_offset(elf32(file,opt+120),40);
    if desc < 0 || elf32(file,opt+124) != 40 { return false; }
    if elf64(file,desc+4) != 0 { return false; }
    for i in 20 { if file[desc+20+i] != 0 { return false; } }
    if !win_name(file,elf32(file,desc+12),"KERNEL32.dll") { return false; }
    let iat = elf32(file,desc+16);
    let span = elf32(file,opt+212);
    if iat != elf32(file,opt+208) || iat%8 != 0 || span < 16 || span > 32 || span%8 != 0 { return false; }
    let names = win_offset(elf32(file,desc),span);
    let table = win_offset(iat,span);
    if names < 0 || table < 0 { return false; }
    for j in 3 { win_slots[j] = 0; }
    let count = span/8-1;
    if elf64(file,names+8*count) != 0 || elf64(file,table+8*count) != 0 { return false; }
    for j in count {
        let hint = elf64(file,names+8*j);
        if hint >= 1048576 || hint != elf64(file,table+8*j) || win_offset(hint as i64,2) < 0 { return false; }
        let name = (hint as i64)+2;
        if win_name(file,name,"ExitProcess") { win_slots[j] = 32; }
        else if win_name(file,name,"GetStdHandle") { win_slots[j] = 64; }
        else if win_name(file,name,"WriteFile") { win_slots[j] = 96; }
        else { return false; }
    }
    win_iat = USER_BASE+iat;
    return true;
}

fn win_validate(file: const u8[:]) -> i64 {
    if !is_pe(file) { return 60; }
    let pe = elf32(file,60);
    let opt = pe+24;
    if opt+240 > file.len || elf16(file,pe+4) != 0x8664 ||
       elf16(file,pe+20) != 240 || (elf16(file,pe+22) & 0x3003) != 3 ||
       elf16(file,opt) != 0x20b || elf16(file,opt+68) != 3 ||
       (elf16(file,opt+70) & 256) == 0 || elf64(file,opt+24) != USER_BASE ||
       elf32(file,opt+32) != PAGE || elf32(file,opt+36) != 512 ||
       elf32(file,opt+108) != 16 { return 61; }
    for j in 16 {
        if j != 1 && j != 12 && elf64(file,opt+112+8*j) != 0 { return 62; }
    }
    let total = elf16(file,pe+6);
    let header = elf32(file,opt+60);
    let size = elf32(file,opt+56);
    if total < 1 || total > 16 || header > PAGE || header%512 != 0 ||
       header < opt+240+total*40 || header > file.len ||
       size > WIN_SHIM-USER_BASE || size%PAGE != 0 { return 63; }
    let pc = elf32(file,opt+16);
    var reached = false;
    var next = PAGE;
    var raw = header;
    loads[0] = Load { USER_BASE,1,USER_BASE,0,header,4,header };
    load_count = 1;
    for j in total {
        let at = opt+240+40*j;
        let mem = elf32(file,at+8);
        let rva = elf32(file,at+12);
        let bytes = elf32(file,at+16);
        let offset = elf32(file,at+20);
        let flags = elf32(file,at+36);
        if rva != next || mem == 0 || rva+mem > size || bytes%512 != 0 ||
           bytes > ((mem+511)/512)*512 || offset+bytes > file.len ||
           (bytes > 0 && offset != raw) || (bytes == 0 && offset != 0) { return 64; }
        if flags != 0x60000020 && flags != 0x40000040 && flags != 0xc0000040 { return 65; }
        let rights = if flags == 0x60000020 { 5 } else { if flags == 0x40000040 { 4 } else { 6 } };
        let pages = (mem+PAGE-1)/PAGE;
        let copied = if bytes > mem { mem } else { bytes };
        if rights == 5 && pc >= rva && pc < rva+copied { reached = true; }
        let base = USER_BASE+rva;
        loads[load_count] = Load { base,pages,base,offset,copied,rights,mem };
        load_count += 1;
        next += pages*PAGE;
        raw += bytes;
    }
    if !reached || next != size || raw != file.len { return 66; }
    if !win_imports(file,opt) { return 67; }
    loads[load_count] = Load { WIN_SHIM,1,WIN_SHIM,0,0,5,PAGE };
    load_count += 1;
    image_pc = (USER_BASE+pc) as u64;
    phdr_va = USER_BASE;
    heap_base = WIN_SHIM+PAGE;
    heap_end = heap_base;
    return 0;
}

// Called in the supervisor-only staging window, before publishing user PTEs.
fn win_fixup(buf: u8[:], dest: i64, s: Load) {
    if s.base == WIN_SHIM {
        win_copy(buf[dest]);
        put64(buf,dest+160,image_pc);
    } else if win_iat >= s.base && win_iat < s.base+s.size {
        for j in 3 {
            if win_slots[j] != 0 {
                put64(buf,dest+win_iat-s.base+8*j,(WIN_SHIM+win_slots[j]) as u64);
            }
        }
    }
}

fn win_write(buf: u8[:], fd: u64, src: u64, size: u64, out: u64) -> i64 {
    if (fd != 1 && fd != 2) || (stdio_open & (1 << (fd as i64))) == 0 { return 0; }
    if size > 65536 || !user_span(buf,out,4,true) { return 0; }
    if console_write(buf,fd,src,size) < 0 { return 0; }
    return if proc_word(buf,out,size as i64) { 1 } else { 0 };
}
