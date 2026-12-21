import src.files;
import src.extents;

// AD01. Sector zero is the root and allocation map. Sector i owns inode i
// and its data exclusively. No linked block chains, no untrusted I/O offsets.
extern fn ata_io(data: u8&, write: i64, lba: i64, sectors: i64) -> i64;
// AD02: two snapshots. Sector 0 publishes generation and CRC last. A node
// occupies one sector with an indirect vector of eight private data sectors.
let BANK = 289;
let STRIDE = 36864;
let DISK_AT = 19*STRIDE;
var extended: bool;
var mounted: bool;
var active_bank: i64;
fn disk_count() -> i64 { return if extended { 33 } else { 8 }; }
// Offsets from the supervisor construction slice (VA 2 MiB).
let TMP_AT = 163*0x200000;
let WORK_AT = 171*0x200000;
let WORK_PAGES = (DISK_AT+BANK*512+4095)/4096;
let TMP_FILE = 2*1048576;
let TMP_ROOM = 4*1048576;
let TMP_PAGES = (TMP_ROOM+33*512+4095)/4096;
let PACKAGE_MAX = 2*1048576;
var tmp_pages: i64;
var work_pages: i64;
extern fn tmp_alias(slot: i64, physical: i64) -> i64;

// The address is recovered from a trusted supervisor PTE, never from
// writable volume bytes. Remove the alias before returning the frame.
fn drop_alias(buf: u8[:], states: u8[:], slot: i64) -> bool {
    let at = TMP_AT+slot*PAGE;
    vm_wipe(buf,at);
    if vm_clean(buf[at]) == 0 { return false; }
    let phys = tmp_alias(slot,0);
    return give_page(states,phys);
}

fn close_work(buf: u8[:], states: u8[:]) -> bool {
    while work_pages > 0 {
        work_pages -= 1;
        if !drop_alias(buf,states,4096+work_pages) { return false; }
    }
    return true;
}

fn open_work(buf: u8[:], states: u8[:]) -> bool {
    if work_pages != 0 || WORK_PAGES > 512 || PFN_AT+8*MAX_FRAMES > VM_AT { return false; }
    while work_pages < WORK_PAGES {
        let phys = take_page(states);
        if phys == 0 {
            if !close_work(buf,states) { proc_bad = true; }
            return false;
        }
        if tmp_alias(4096+work_pages,phys) != 0 { proc_bad = true; }
        vm_wipe(buf,WORK_AT+work_pages*PAGE);
        work_pages += 1;
    }
    return true;
}

fn tmp_release(buf: u8[:], states: u8[:]) {
    while tmp_pages > 0 {
        tmp_pages -= 1;
        if !drop_alias(buf,states,tmp_pages) { proc_bad = true; }
    }
}
fn tmp_reserve(buf: u8[:], states: u8[:]) -> bool {
    return reserve_alias(buf,states,TMP_PAGES);
}
fn reserve_alias(buf: u8[:], states: u8[:], pages: i64) -> bool {
    if pages < 0 || pages > MAX_LOAD_PAGES { return false; }
    while tmp_pages < pages {
        let frame = take_page(states);
        if frame == 0 { tmp_release(buf,states); return false; }
        if tmp_alias(tmp_pages,frame) != 0 { proc_bad = true; }
        vm_wipe(buf,TMP_AT+tmp_pages*PAGE);
        tmp_pages += 1;
    }
    return true;
}
fn disk_room() -> i64 {
    if ram_boot { return TMP_FILE; }
    if packed { return (bank_size-DIRECTORY)*BLOCK; }
    return if extended { 8*BLOCK } else { ROOM };
}
fn disk_bit(data: const u8[:], id: i64) -> bool {
    let offset = if extended { 16+id/8 } else { 7 };
    return ((data[offset] as i64) & (1 << (id%8))) != 0;
}
fn disk_toggle(data: u8[:], id: i64) {
    let offset = if extended { 16+id/8 } else { 7 };
    data[offset] = ((data[offset] as i64) ^ (1 << (id%8))) as u8;
}
fn vector(data: u8[:], id: i64) {
    for j in 8 { short_store(data,id*BLOCK+64+j*2,33+(id-1)*8+j); }
}
fn clear_node(data: u8[:], id: i64) {
    if ram_boot { disk_resize(data,id,0); }
    else if extended && !packed { for j in disk_room() { data[nodes[id].offset+j] = 0; } }
    let k = id*BLOCK;
    for j in BLOCK { data[k+j] = 0; }
    disk_toggle(data,id);
}
var crc_lookup: u32[256];
fn crc(data: const u8[:]) -> u32 {
    let length = if packed { DIRECTORY*BLOCK } else { data.len };
    return crc_more(crc_more(0,data[0..32]),data[36..length]);
}
fn crc_more(previous: u32, data: const u8[:]) -> u32 {
    if crc_lookup[1] == 0 {
        for i in 256 {
            var x = i as u32;
            for j in 8 {
                if (x & 1) != 0 { x = (x >> 1) ^ 0xedb88320; }
                else { x >>= 1; }
            }
            crc_lookup[i] = x;
        }
    }
    var sum = ~previous;
    for i in data.len {
        sum = (sum >> 8) ^ crc_lookup[((sum ^ data[i]) & 255) as i64];
    }
    return ~sum;
}
// A read error cannot prove that a competing generation is invalid.
// Return -5 on I/O failure, 0 for malformed bytes, 1 for a valid bank.
fn read_bank(data: u8[:], bank: i64) -> i64 {
    let start = bank*BANK;
    if ata_io(data[0],0,start,33) != 0 || ata_io(data[33*BLOCK],0,start+33,128) != 0 ||
       ata_io(data[161*BLOCK],0,start+161,128) != 0 { return -5; }
    return if elf32(data,32) == crc(data) && disk_valid(data) { 1 } else { 0 };
}
fn disk_mount(data: u8[:]) -> bool {
    if mounted { return true; }
    packed = false;
    if ram_boot {
        extended = true;
        tmp_init(data);
        mounted = disk_valid(data);
        return mounted;
    }
    let capacity = ata_identify(data[0]);
    if capacity < 8 { return false; }
    // Bound both scans, even for two bad copies. Keep the eight-sector
    // legacy parser separate from the two-bank formats on untrusted media.
    if media_only && ((capacity != 8 && capacity < 2*BANK) ||
       capacity > 2*(DIRECTORY+MAX_FILE/BLOCK)) { return false; }
    packed = capacity > 2*BANK;
    bank_size = capacity/2;
    extended = false;
    if !packed && ata_io(data[0],0,0,8) != 0 { return false; }
    // Never let a torn AD02 prefix hide an intact second bank.
    if media_only && capacity == 8 {
        mounted = disk_valid(data);
        return mounted;
    }
    if !media_only && !packed && (elf32(data,0) == 0x31304441 || (data[4] == 1 && data[5] == 8)) && disk_valid(data) {
        return true;
    }
    extended = true;
    // Rank candidates by their untrusted generation only. A successful
    // mount still requires every CRC, geometry and inode check. Avoid
    // scanning the entire payload twice when bank zero is newest.
    if packed {
        if ata_io(data[0],0,0,1) != 0 { return false; }
        let first = elf64(data,24);
        if ata_io(data[0],0,bank_size,1) != 0 { return false; }
        let last = elf64(data,24);
        active_bank = if first > last { 0 } else { 1 };
        var same = first == last;
        let result = read_snapshot(data,active_bank,same);
        if result < 0 { return false; }
        if result == 0 {
            active_bank = 1-active_bank;
            same = false;
            if read_snapshot(data,active_bank,same) != 1 { return false; }
        } else if first == last && !same {
            // The right copy is valid. Only a proven invalid left copy
            // permits fallback. Reload right to restore nodes and links.
            if read_snapshot(data,0,same) != 0 { return false; }
            if read_snapshot(data,1,same) != 1 { return false; }
        }
        mounted = true;
        return true;
    }
    let left = read_bank(data,0);
    if left < 0 { return false; }
    let a = left == 1;
    let ver = elf64(data,24);
    let right = read_bank(data,1);
    if right < 0 { return false; }
    let b = right == 1;
    if a && b && ver == elf64(data,24) {
        var sector: u8[512] = [0;512];
        var identical = true;
        if !compare_blocks(sector,data,BANK,0,identical) || !identical { return false; }
    }
    active_bank = 1;
    if a && (!b || ver > elf64(data,24)) {
        if read_bank(data,0) != 1 { return false; }
        active_bank = 0;
    } else if !b { return false; }
    mounted = true;
    return true;
}
fn publish(data: u8[:]) -> i64 {
    let bank = 1-active_bank;
    let start = bank*BANK;
    let gen = elf64(data,24);
    if gen == ~0 { mounted = false; return -5; }
    put64(data,24,gen+1);
    let check = crc(data);
    for j in 4 { data[32+j] = (check >> (j*8)) as u8; }
    if ata_io(data[BLOCK],1,start+1,32) != 0 || ata_io(data[33*BLOCK],1,start+33,128) != 0 ||
       ata_io(data[161*BLOCK],1,start+161,128) != 0 || ata_io(data[0],1,start,1) != 0 {
        mounted = false;
        return -5;
    }
    active_bank = bank;
    return 0;
}
var disk_boot: bool;
var disk_read: bool;
var ram_boot: bool;
var tmp_arg: u8[128];
var tmp_count: i64;
var creation_mask: u64 = 18;
// Credentials are assigned by the loader. No superuser or saved-ID override.
var task_uid: i64 = 1000;
var task_gid: i64 = 1000;

// The temporary volume shares AD02 validation. Never read or flush an ATA
// sector here. Keep only a root and /tmp, private to this application family.
fn tmp_init(data: u8[:]) {
    let magic = "AD02";
    for j in magic.len { data[j] = magic[j]; }
    data[4] = 2;
    data[5] = 33;
    data[16] = 3;
    vector(data,1);
    short_store(data,8,493);
    short_store(data,10,1000);
    short_store(data,12,1000);
    data[BLOCK] = 2;
    data[BLOCK+2] = 3;
    short_store(data,BLOCK+6,448);
    short_store(data,BLOCK+8,task_uid);
    short_store(data,BLOCK+10,task_gid);
    data[BLOCK+12] = 1;
    data[BLOCK+13] = 1;
    let tmp = "tmp";
    for j in tmp.len { data[BLOCK+16+j] = tmp[j]; }
}
var disk_flags: u8[FD_CAP];
let BLOCK = 512;
let CONTENT = 64;
let ROOM = BLOCK-CONTENT;
let LABEL = 48;

fn short_store(data: u8[:], at: i64, n: i64) {
    data[at] = n as u8;
    data[at+1] = (n >> 8) as u8;
}

fn disk_valid(data: const u8[:]) -> bool {
    if data.len != (if ram_boot { TMP_PAGES*PAGE } else { BANK*BLOCK }) { return false; }
    if extended {
        if media_only && (elf64(data,16) >> 33) != 0 { return false; }
        let magic = if packed { 0x33304441 } else { 0x32304441 };
        if elf32(data,0) != magic || data[4] != (if packed { 3 } else { 2 }) || data[5] != 33 ||
           data[6] != 0 || data[7] != 0 || !disk_bit(data,0) || data[20] > 1 ||
           elf16(data,8) != 493 || elf16(data,10) != 1000 || elf16(data,12) != 1000 { return false; }
    } else if elf32(data,0) != 0x31304441 || data[4] != 1 || data[5] != 8 ||
       data[6] != 0 || (data[7] & 1) == 0 || elf16(data,8) != 493 ||
       elf16(data,10) != 1000 || elf16(data,12) != 1000 { return false; }
    var remaining = TMP_ROOM;
    nodes[0] = Node { kind: 2, .. };
    for j in disk_count()-1 {
        let i = j+1;
        let k = i*BLOCK;
        let kind = data[k] as i64;
        let used = disk_bit(data,i);
        nodes[i] = Node { .. };
        if used != (kind != 0) { return false; }
        if kind == 0 {
            for x in BLOCK { if data[k+x] != 0 { return false; } }
            continue;
        }
        let parent = data[k+1] as i64;
        let n = data[k+2] as i64;
        let size = if packed { elf64(data,k+64) as i64 } else { if ram_boot { elf32(data,k+80) } else { elf16(data,k+4) } };
        if kind > 3 || parent >= disk_count() || n == 0 || n > LABEL ||
           size > disk_room() || (kind == 2 && size != 0) || (kind == 3 && (size == 0 || size >= PATH_CAP)) ||
           elf16(data,k+6) > 511 || data[k+12] != i || data[k+13] != 1 { return false; }
        if data[k+16] == '.' && (n == 1 || (n == 2 && data[k+17] == '.')) { return false; }
        for x in n { if data[k+16+x] == 0 || data[k+16+x] == '/' { return false; } }
        for prev in i {
            let other = nodes[prev];
            if other.parent != parent || other.width != n { continue; }
            var same = true;
            for x in n { if data[other.label+x] != data[k+16+x] { same = false; break; } }
            if same { return false; }
        }
        var body = k+CONTENT;
        if packed {
            body = if kind == 3 { link_slot(i) } else { (elf64(data,k+72) as i64)*BLOCK };
        } else if extended {
            for j in 8 {
                if elf16(data,k+64+2*j) != 33+(i-1)*8+j { return false; }
            }
            body = elf16(data,k+64)*BLOCK;
            if ram_boot {
                if size > remaining { return false; }
                body = 33*BLOCK+TMP_ROOM-remaining;
                remaining -= size;
            }
        }
        if kind == 3 {
            for x in size { if data[body+x] == 0 { return false; } }
        }
        nodes[i] = Node { parent,kind,k+16,n,body,size };
    }
    for i in disk_count() {
        if nodes[i].kind == 0 { continue; }
        var p = nodes[i].parent;
        for j in disk_count() {
            if p == 0 { break; }
            if nodes[p].kind != 2 { return false; }
            p = nodes[p].parent;
        }
        if p != 0 { return false; }
    }
    return true;
}

fn disk_commit(data: u8[:]) -> i64 {
    if packed { return snapshot_commit(data,data,0,0,0,0); }
    if !disk_valid(data) { mounted = false; return -5; }
    if ram_boot { return 0; }
    if extended { return publish(data); }
    return ata_io(data[0],1,0,8);
}

fn allowed(data: const u8[:], i: i64, need: i64) -> bool {
    let k = if i == 0 { 8 } else { i*BLOCK+6 };
    let shift = if elf16(data,k+2) == task_uid { 6 } else { if elf16(data,k+4) == task_gid { 3 } else { 0 } };
    return ((elf16(data,k) >> shift) & need) == need;
}

// access/chmod and their directory-relative forms share the same path
// traversal as open. Access checks are advisory. open still checks afresh.
fn mode_call(op: u64) -> bool {
    return op == 21 || op == 90 || op == 268 || op == 269;
}

fn path_mode(buf: const u8[:], data: u8[:], op: u64, a: u64, b: u64, c: u64) -> i64 {
    let relative = op == 268 || op == 269;
    let dir = if relative { a } else { 0xffffff9c };
    let bits = if relative { c } else { b };
    let query = op == 21 || op == 269;
    if (query && bits > 7) || (!query && bits > 511) { return -22; }
    let len = read_path(buf,if relative { b } else { a });
    if len < 0 { return len; }
    if ram_boot && !console_boot && (dir == 0xffffff9c || dir == ~99) && len == 5 &&
       elf32(pathbuf,0) == 0x67616d69 && pathbuf[4] == 'e' {
        if !query { return -30; }
        return if bits == 0 || bits == 4 { 0 } else { -13 };
    }
    let id = resolve_path(data,dir,len);
    if id < 0 { return id; }
    if media_only {
        if !query { return -30; }
        if (bits & 2) != 0 || ((bits & 1) != 0 && nodes[id].kind != 2) { return -13; }
    }
    if !disk_boot {
        if !query { return -30; }
        let mask = if nodes[id].kind == 1 { 4 } else { 5 };
        return if (bits & (mask as u64)) == bits { 0 } else { -13 };
    }
    if query { return if allowed(data,id,bits as i64) { 0 } else { -13 }; }
    // The disk formats require a fixed root. Do not publish an invalid volume.
    if id == 0 { return -1; }
    let at = id*BLOCK+6;
    if elf16(data,at+2) != task_uid { return -1; }
    if elf16(data,at) == bits as i64 { return 0; }
    short_store(data,at,bits as i64);
    return disk_commit(data);
}

// Resolve the parent, leaving the final component untouched for unlink
// and rename. All nodes are relative to the same volume, even after links.
fn disk_name(buf: const u8[:], data: const u8[:], dir: u64, path: u64, name: u8[:], policy: u64) -> i64 {
    let n = read_path(buf,path);
    if n < 0 { return n; }
    var at = n;
    while at > 0 && pathbuf[at-1] != '/' { at -= 1; }
    if n-at == 0 { return -22; }
    if n-at > LABEL { return -36; }
    if pathbuf[at] == '.' && (n-at == 1 || (n-at == 2 && pathbuf[at+1] == '.')) { return -22; }
    name[0] = (n-at) as u8;
    for j in n-at { name[1+j] = pathbuf[at+j]; }
    let parent = walk_path(data,dir,at,policy);
    if parent < 0 { return parent; }
    if nodes[parent].kind != 2 { return -20; }
    if !allowed(data,parent,3) { return -13; }
    return parent;
}

var disk_held: i64;
fn disk_busy(id: i64) -> bool {
    if (disk_held & (1 << id)) != 0 { return true; }
    for i in FD_CAP { if handles[i].node == id+1 { return true; } }
    return false;
}

// Packed RAM volume. Only the tail after the changed inode moves.
// All capacity and user range checks precede modification.
fn tmp_left(id: i64) -> i64 {
    var left = TMP_ROOM;
    for i in 33 { if i != id { left -= nodes[i].size; } }
    return left;
}

fn tmp_resize(data: u8[:], id: i64, size: i64) -> i64 {
    var start = 33*BLOCK;
    for i in id { start += nodes[i].size; }
    let old = nodes[id].size;
    let tail = 33*BLOCK+TMP_ROOM-tmp_left(id)-start;
    if size > old {
        for j in tail { data[start+size+tail-1-j] = data[start+old+tail-1-j]; }
        for j in size-old { data[start+old+j] = 0; }
    } else if size < old {
        for j in tail { data[start+size+j] = data[start+old+j]; }
        for j in old-size { data[start+size+tail+j] = 0; }
    }
    for j in 4 { data[id*BLOCK+80+j] = (size >> (8*j)) as u8; }
    return start;
}

fn disk_resize(data: u8[:], id: i64, next: i64) {
    let k = id*BLOCK;
    if ram_boot {
        if tmp_resize(data,id,next) != nodes[id].offset { proc_bad = true; }
        return;
    }
    if packed { put64(data,k+64,next as u64); return; }
    let old = nodes[id].size;
    let first = if old < next { old } else { next };
    for j in disk_room()-first { data[nodes[id].offset+first+j] = 0; }
    short_store(data,k+4,next);
}

fn disk_change(buf: u8[:], data: u8[:], op: u64, a: u64, b: u64, c: u64, d: u64, policy: u64) -> i64 {
    var name: u8[49] = [0;49];
    let dir = if op == 266 { b } else { a };
    let path = if op == 266 { c } else { b };
    let parent = disk_name(buf,data,dir,path,name,policy);
    if parent < 0 { return parent; }
    let part = name[1..1+(name[0] as i64)];
    var id = lookup(data,parent,part,disk_count());
    if op == 263 || op == 264 || op == 267 {
        if id < 0 { return id; }
        let item = nodes[id];
        if op == 267 {
            if item.kind != 3 || d == 0 { return -22; }
            let len = if d < item.size as u64 { d as i64 } else { item.size };
            if copy_out(buf,c,data[item.offset..item.offset+len]) != 0 { return -14; }
            return len;
        }
        let k = id*BLOCK;
        if op == 263 {
            if c != 0 && c != 512 { return -22; }
            if item.kind == 2 && c == 0 { return -21; }
            if item.kind != 2 && c != 0 { return -20; }
            if disk_busy(id) { return -16; }
            for j in disk_count() { if nodes[j].parent == id { return -39; } }
            clear_node(data,id);
        } else {
            let to = disk_name(buf,data,c,d,name,0);
            if to < 0 { return to; }
            // The resolved parent can point back into the source through
            // '..' or a link. Reject the move before changing either node.
            if item.kind == 2 {
                var ancestor = to;
                for step in disk_count() {
                    if ancestor == 0 { break; }
                    if ancestor == id { return -22; }
                    ancestor = nodes[ancestor].parent;
                }
                if ancestor != 0 { return -5; }
            }
            let dest = lookup(data,to,name[1..1+(name[0] as i64)],disk_count());
            if dest == id { return 0; }
            if dest >= 0 {
                if nodes[dest].kind == 2 || item.kind == 2 { return -17; }
                if disk_busy(dest) { return -16; }
                clear_node(data,dest);
            }
            data[k+1] = to as u8;
            data[k+2] = name[0];
            for j in LABEL { data[k+16+j] = if j < name[0] { name[j+1] } else { 0 }; }
        }
        return disk_commit(data);
    }
    if id >= 0 { return -17; }
    id = 1;
    while id < disk_count() && nodes[id].kind != 0 { id += 1; }
    if id == disk_count() { return -28; }
    let k = id*BLOCK;
    var target_len = 0;
    if op == 266 {
        target_len = read_path(buf,a);
        if target_len < 0 { return target_len; }
        if ram_boot && target_len > tmp_left(id) { return -28; }
        if packed && target_len > space_left(id) { return -28; }
        if target_len > disk_room() { return -36; }
    }
    disk_toggle(data,id);
    if extended && !packed { vector(data,id); }
    data[k] = if op == 258 { 2 } else { if op == 266 { 3 } else { 1 } };
    data[k+1] = parent as u8;
    data[k+2] = name[0];
    for j in part.len { data[k+16+j] = part[j]; }
    let mode = if op == 258 { c } else { d };
    short_store(data,k+6,if op == 266 { 511 } else { (mode & 511 & ~creation_mask) as i64 });
    short_store(data,k+8,task_uid);
    short_store(data,k+10,task_gid);
    data[k+12] = id as u8;
    data[k+13] = 1;
    if op == 266 {
        var dest = k+CONTENT;
        if ram_boot { dest = tmp_resize(data,id,target_len); }
        else if packed {
            put64(data,k+64,target_len as u64);
            dest = link_slot(id);
        } else {
            short_store(data,k+4,target_len);
            if extended { dest = 33*BLOCK+(id-1)*disk_room(); }
        }
        for j in target_len { data[dest+j] = pathbuf[j]; }
    }
    if disk_commit(data) != 0 { return -5; }
    return if op == 257 { id } else { 0 };
}

fn disk_open(buf: u8[:], data: u8[:], dir: u64, path: u64, flags: u64, mode: u64, policy: u64) -> i64 {
    let access = flags & 3;
    if (flags & ~0x906c3) != 0 || access == 3 || (access == 0 && (flags & 512) != 0) { return -22; }
    var fd = 3;
    while fd < fd_ceiling && (handles[fd].node != 0 || handles[fd].pos != 0) { fd += 1; }
    if fd == fd_ceiling { return -24; }
    let len = read_path(buf,path);
    if len < 0 { return len; }
    if ram_boot && !console_boot && (dir == 0xffffff9c || dir == ~99) && len == 5 &&
       elf32(pathbuf,0) == 0x67616d69 && pathbuf[4] == 'e' {
        if (flags & ~0x80000) != 0 { return -30; }
        handles[fd] = Handle { 34,0,(flags & 0x80000) != 0,FD_READ };
        return fd;
    }
    var id = walk_path(data,dir,len,policy | (flags & 192));
    if id == -2 && (flags & 64) != 0 {
        if (flags & 65536) != 0 { return -22; }
        id = disk_change(buf,data,257,dir,path,flags,mode,policy);
    } else if id >= 0 {
        if (flags & 192) == 192 { return -17; }
        if (flags & 65536) != 0 && nodes[id].kind != 2 { return -20; }
        if nodes[id].kind == 2 && access != 0 { return -21; }
        if !allowed(data,id,if access == 0 { 4 } else { if access == 1 { 2 } else { 6 } }) { return -13; }
        if (flags & 512) != 0 {
            disk_resize(data,id,0);
            if disk_commit(data) != 0 { return -5; }
        }
    }
    if id < 0 { return id; }
    var rights = FD_STAT | FD_SYNC;
    if nodes[id].kind == 2 { rights |= FD_LOOKUP; }
    else {
        rights |= FD_SEEK;
        if access != 1 { rights |= FD_READ; }
        if access != 0 { rights |= FD_WRITE | FD_RESIZE; }
    }
    handles[fd] = Handle { id+1,0,(flags & 0x80000) != 0,rights as u8 };
    disk_flags[fd] = (access | ((flags >> 8) & 4)) as u8;
    return fd;
}

// Linux x86-64 open_how v0. Read the entire structure once into kernel
// memory, before resolving the name or creating or truncating anything.
fn open_request(buf: u8[:], data: u8[:], op: u64, dir: u64, path: u64, c: u64, d: u64) -> i64 {
    var flags = c;
    var mode = d;
    var policy = 0 as u64;
    if op == 437 {
        if d < 24 { return -22; }
        if d > 24 { return -7; }
        if !user_span(buf,c,24,false) { return -14; }
        var how: u8[24] = [0; 24];
        for i in 24 { how[i] = buf[copy_source(buf,(c as i64)+i)]; }
        flags = elf64(how,0);
        mode = elf64(how,8);
        policy = elf64(how,16);
        if (policy & ~28) != 0 || (policy & 24) == 24 { return -22; }
        if mode > 511 || (mode != 0 && (flags & 64) == 0) { return -22; }
    }
    if op == 257 && console_boot {
        let device = virtual_open(buf,path,flags);
        if device != 0 { return device; }
    }
    if (flags & 0x643) != 0 {
        if (task_allow & 2) == 0 { return -1; }
        if media_only || (console_boot && fs_boot) { return -30; }
    }
    policy |= flags & NOFOLLOW;
    flags &= ~NOFOLLOW;
    if disk_boot { return disk_open(buf,data,dir,path,flags,mode,policy); }
    return ro_open(buf,dir,path,flags,policy);
}

fn disk_call(buf: u8[:], data: u8[:], op: u64, a: u64, b: u64, c: u64, d: u64) -> i64 {
    if op == 3 { return ro_io(buf,op,a,b,c); }
    if !disk_mount(data) { return -5; }
    if op == 217 { return dir_read(buf,data,a,b,c); }
    if mode_call(op) { return path_mode(buf,data,op,a,b,c); }
    if op == 257 || op == 437 { return open_request(buf,data,op,a,b,c,d); }
    // Explicit allowlist: read, fstat, seek, flush (no-op), readlinkat.
    if media_only && op != 0 && op != 5 && op != 8 && op != 74 && op != 75 && op != 267 { return -30; }
    if op >= 258 { return disk_change(buf,data,op,a,b,c,d,0); }
    if a < 3 || a >= FD_CAP || handles[a as i64].node == 0 { return -9; }
    let fd = a as i64;
    let id = handles[fd].node-1;
    if ram_boot && id == 33 {
        if op != 0 { return -30; }
        if !permits(fd,FD_READ) { return -13; }
        let at = handles[fd].pos;
        if at >= fs_size { return 0; }
        let size = if c < (fs_size-at) as u64 { c as i64 } else { fs_size-at };
        if copy_out(buf,b,buf[fs_start+at..fs_start+at+size]) != 0 { return -14; }
        handles[fd].pos += size;
        return size;
    }
    let n = nodes[id];
    if op == 74 || op == 75 {
        if !permits(fd,FD_SYNC) { return -13; }
        return 0; // Each write already flushes the ATA cache.
    }
    if op == 5 {
        if !permits(fd,FD_STAT) { return -13; }
        let k = if id == 0 { 8 } else { id*BLOCK+6 };
        var fields: u8[144] = [0; 144];
        put64(fields,8,(id+1) as u64);
        put64(fields,16,1);
        let tag = if n.kind == 2 { 0x4000 } else { 0x8000 };
        short_store(fields,24,tag | elf16(data,k));
        short_store(fields,28,elf16(data,k+2));
        short_store(fields,32,elf16(data,k+4));
        put64(fields,48,n.size as u64);
        put64(fields,56,BLOCK);
        put64(fields,64,if packed { sectors(n.size) as u64 } else { 1 });
        return copy_out(buf,b,fields);
    }
    if op == 8 { return ro_io(buf,op,a,b,c); }
    if n.kind == 2 { return if op == 0 { -21 } else { -9 }; }
    let flags = disk_flags[fd] as i64;
    var pos = handles[fd].pos;
    if op == 0 {
        if (flags & 3) == 1 { return -9; }
        if !permits(fd,FD_READ) { return -13; }
        if c == 0 { return 0; }
        if pos >= n.size { return 0; }
        let left = n.size-pos;
        let count = if c < left as u64 { c as i64 } else { left };
        if packed {
            let err = extent_read(buf,data,n.offset+pos,b,count);
            if err != 0 { return err; }
        } else if copy_out(buf,b,data[n.offset+pos..n.offset+pos+count]) != 0 { return -14; }
        handles[fd].pos += count;
        return count;
    }
    if (flags & 3) == 0 { return -9; }
    if op == 77 {
        if !permits(fd,FD_RESIZE) { return -13; }
        if (b as i64) < 0 { return -22; }
        if packed && b > space_left(id) as u64 { return -28; }
        if b > disk_room() as u64 { return -27; }
        if ram_boot && b > tmp_left(id) as u64 { return -28; }
        disk_resize(data,id,b as i64);
        return disk_commit(data);
    }
    if op != 1 || !permits(fd,FD_WRITE) { return -13; }
    if c == 0 { return 0; }
    if (flags & 4) != 0 { pos = n.size; }
    if packed {
        let room = space_left(id);
        if pos > room || c > (room-pos) as u64 { return -28; }
    }
    if pos > disk_room() || c > (disk_room()-pos) as u64 { return -27; }
    if ram_boot && pos+(c as i64) > tmp_left(id) { return -28; }
    if !user_span(buf,b,c,false) { return -14; }
    let end = pos+(c as i64);
    if end > n.size { disk_resize(data,id,end); }
    if packed {
        let err = snapshot_commit(buf,data,id,pos,b as i64,c as i64);
        if err != 0 { return err; }
        handles[fd].pos = end;
        return c as i64;
    }
    var done = 0;
    while done < c as i64 {
        let src = copy_source(buf,(b as i64)+done);
        let chunk = PAGE-src%PAGE;
        let len = if chunk < (c as i64)-done { chunk } else { (c as i64)-done };
        for j in len { data[n.offset+pos+done+j] = buf[src+j]; }
        done += len;
    }
    if disk_commit(data) != 0 { return -5; }
    handles[fd].pos = end;
    return c as i64;
}
