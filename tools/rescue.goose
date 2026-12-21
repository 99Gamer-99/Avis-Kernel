// Offline recovery for the fixed Avis BIOS image. Never boot the input or
// follow a guest path. The Make target publishes the result with link(2).
import std;
import os;

let prefix = 1048576;
let bank_size = 15360*512;
let volume = prefix+2*bank_size;
let metadata = 33*512;

fn le(x: const u8[:], p: i64, n: i64) -> u64 {
    var result = 0 as u64;
    for i in n { result |= (x[p+i] as u64) << (i*8); }
    return result;
}

fn crc(previous: u32, part: const u8[:]) -> u32 {
    var c = ~previous;
    for i in part.len {
        c ^= part[i];
        for j in 8 {
            c = if (c & 1) == 0 { c >> 1 } else { (c >> 1) ^ 0xedb88320 };
        }
    }
    return ~c;
}

// No variable-length dereference until the fixed table, range and parent
// indices have been checked. Return zero on failure or the first free byte.
fn scan(b: const u8[:]) -> i64 {
    if b.len != bank_size || b[0..4] != "AD03" || le(b,4,4) != 0x2103 ||
       le(b,8,2) != 493 || le(b,10,2) != 1000 || le(b,12,2) != 1000 ||
       le(b,24,8) == 0 || le(b,40,8) != 15360 { return 0; }
    if crc(crc(0,b[0..32]),b[36..metadata]) != le(b,32,4) { return 0; }
    let mask = le(b,16,8);
    if (mask & 1) == 0 || mask >> 33 != 0 { return 0; }
    var cursor = metadata;
    for slot in 32 {
        let id = slot+1;
        let k = 512*id;
        let kind = b[k];
        if ((mask >> id & 1) == 1) != (kind != 0) { return 0; }
        if kind == 0 {
            for j in 512 { if b[k+j] != 0 { return 0; } }
            continue;
        }
        let parent = b[k+1] as i64;
        let n = b[k+2] as i64;
        if kind > 3 || parent > 32 || n == 0 || n > 48 || le(b,k+6,2) > 511 ||
           b[k+12] != id || b[k+13] != 1 { return 0; }
        let name = b[k+16..k+16+n];
        if name == "." || name == ".." { return 0; }
        for i in n { if name[i] == 0 || name[i] == '/' { return 0; } }
        for j in slot {
            let q = (j+1)*512;
            if b[q+1] == parent && b[q+2] == n && b[q+16..q+16+n] == name { return 0; }
        }
        var p = parent;
        for j in 32 {
            if p == 0 { break; }
            if p > 32 || b[p*512] != 2 { return 0; }
            p = b[p*512+1];
        }
        if p != 0 { return 0; }
        let length = le(b,k+64,8);
        if length > (bank_size-cursor) as u64 || le(b,k+72,8) != (cursor/512) as u64 ||
           (kind == 2 && length != 0) || (kind == 3 && (length == 0 || length > 1024)) { return 0; }
        let end = cursor+((length as i64+511)/512)*512;
        if crc(0,b[cursor..end]) != le(b,k+80,4) { return 0; }
        if kind == 3 { for j in length as i64 { if b[cursor+j] == 0 { return 0; } } }
        cursor = end;
    }
    return cursor;
}

// Guest paths are never used in host file operations. A positive result
// is an existing regular file. A negative result encodes a missing leaf
// and its parent. Reject every intermediate link, alias and empty name.
fn locate(b: const u8[:], path: const u8[:]) -> i64 {
    if path.len < 2 || path.len > 127 || path[0] != '/' { return 0; }
    var parent = 0;
    var start = 1;
    while start < path.len {
        var end = start;
        while end < path.len && path[end] != '/' {
            let ch = path[end];
            if !(ch >= 'A' && ch <= 'Z') && !(ch >= 'a' && ch <= 'z') &&
               !(ch >= '0' && ch <= '9') && ch != '.' && ch != '-' && ch != '_' { return 0; }
            end += 1;
        }
        let name = path[start..end];
        if name.len == 0 || name.len > 48 || name == "." || name == ".." { return 0; }
        var found = 0;
        for j in 32 {
            let at = (j+1)*512;
            if b[at+1] == parent && b[at+2] == name.len &&
               b[at+16..at+16+name.len] == name { found = j+1; break; }
        }
        if end == path.len {
            if found == 0 { return -1-parent; }
            return if b[found*512] == 1 { found } else { 0 };
        }
        if found == 0 || b[found*512] != 2 { return 0; }
        parent = found;
        start = end+1;
    }
    return 0;
}

fn store(d: u8[:], at: i64, value: u64, bytes: i64) {
    for i in bytes { d[at+i] = ((value >> (8*i)) & 255) as u8; }
}

// Entries and payloads are packed in slot order. A deleted slot may
// precede surviving data, including zero-length files and directories.
fn insert_file(b: u8[:], used: i64, parent: i64, path: const u8[:], data: const u8[:]) -> bool {
    let gen = le(b,24,8);
    var id = 1;
    while id <= 32 && b[512*id] != 0 { id += 1; }
    let sectors = (data.len+511)/512;
    let span = sectors*512;
    if id > 32 || gen == ~0 || span > bank_size-used { return false; }
    var pos = used;
    for j in 32-id {
        let other = 512*(id+1+j);
        if b[other] == 0 { continue; }
        let sector_no = le(b,other+72,8);
        if sector_no*512 < pos as u64 { pos = (sector_no*512) as i64; }
        store(b,other+72,sector_no+(sectors as u64),8);
    }
    if span > 0 {
        for i in used-pos { b[used+span-1-i] = b[used-1-i]; }
        for i in span { b[pos+i] = if i < data.len { data[i] } else { 0 }; }
    }
    var start = path.len;
    while start > 0 && path[start-1] != '/' { start -= 1; }
    let name = path[start..path.len];
    let k = 512*id;
    b[k] = 1;
    b[k+1] = parent as u8;
    b[k+2] = name.len as u8;
    store(b,k+6,384,2);
    store(b,k+8,1000,2);
    store(b,k+10,1000,2);
    b[k+12] = id as u8;
    b[k+13] = 1;
    for i in name.len { b[k+16+i] = name[i]; }
    store(b,k+64,data.len as u64,8);
    store(b,k+72,(pos/512) as u64,8);
    store(b,k+80,crc(0,b[pos..pos+span]),4);
    store(b,16,le(b,16,8) | ((1 as u64) << id),8);
    store(b,24,gen+1,8);
    store(b,32,crc(crc(0,b[0..32]),b[36..metadata]),4);
    return scan(b) == used+span && locate(b,path) == id && b[pos..pos+data.len] == data;
}

fn save_checked(path: const u8[:], bytes: const u8[:]) {
    assert(write_file_atomic(path,bytes));
    var saved: u8[>..] = [];
    assert(read_file(path,0,bytes.len+1,saved) == bytes.len && saved == bytes);
}

fn main() {
    let a = args();
    assert(a.len >= 4 && a.len <= 6 && !file_exists(a[3]));
    var old: u8[>..] = [];
    var image: u8[>..] = [];
    if read_file(a[1],0,volume+1,old) != volume ||
       (a.len != 5 && (read_file(a[2],0,prefix,image) != prefix || image[512..520] != "AVISHD01")) {
        print("Invalid image length or template");
        return;
    }
    let left = old[prefix..prefix+bank_size];
    let right = old[prefix+bank_size..volume];
    let l = scan(left);
    let r = scan(right);
    if l == 0 && r == 0 { print("No valid AD03 bank"); return; }
    if l > 0 && r > 0 && le(left,24,8) == le(right,24,8) && left[0..l] != right[0..r] {
        print("Conflicting AD03 generations"); return;
    }
    let use_right = l == 0 || (r != 0 && le(right,24,8) > le(left,24,8));
    let good = if use_right { right[0..r] } else { left[0..l] };
    if a.len == 5 {
        let id = locate(good,a[4]);
        if id <= 0 { print("Expected a regular file"); return; }
        let at = (le(good,id*512+72,8)*512) as i64;
        let length = le(good,id*512+64,8) as i64;
        save_checked(a[3],good[at..at+length]);
        print("Exported bytes ",length);
        return;
    }
    // Never rebuild a login disk with the ordinary unauthenticated shell.
    let login = image[528..536] == "AVLGN001";
    if login != (locate(good,"/.avis-account") > 0) || (old[528..536] == "AVLGN001" && !login) {
        print("Login disk requires a matching login template");
        return;
    }
    image.resize(volume,0);
    let bank = image[prefix..prefix+bank_size];
    for i in good.len { bank[i] = good[i]; }
    if a.len == 6 {
        let found = locate(good,a[4]);
        if found >= 0 { print("Expected a new file in an existing directory"); return; }
        var incoming: u8[>..] = [];
        let length = read_file(a[5],0,bank_size-good.len+1,incoming);
        if length < 0 || length > bank_size-good.len ||
           !insert_file(bank,good.len,-1-found,a[4],incoming) {
            print("Import failed or volume full"); return;
        }
        print("Imported bytes ",length,", mode 0600");
    }
    for i in bank.len { image[prefix+bank_size+i] = bank[i]; }
    save_checked(a[3],image);
    print("AD03 generation ",le(bank,24,8),", source banks ",(if l > 0 { 1 } else { 0 })+(if r > 0 { 1 } else { 0 }));
}
