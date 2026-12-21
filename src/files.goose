import src.loader;

// AVFS1. Entry zero is the implicit root, parents precede their children.
let FS_CAP = 1048576;
let DYN_CAP = 4*FS_CAP;
var dyn_boot: bool;
var pie: bool;
let PATH_CAP = 1025;
let FD_CAP = 32;
var fd_ceiling: i64;
extern fn fs_window(enable: i64);
var fs_start: i64;
var fs_size: i64;
var fs_count: i64;
var fs_boot: bool;
var media_only: bool;
var fs_arg: u8[PATH_CAP+1];
var pathbuf: u8[PAGE];
struct Node {
    parent: i64 = 0,
    kind: i64 = 0,
    label: i64 = 0,
    width: i64 = 0,
    offset: i64 = 0,
    size: i64 = 0
}
// Rights belong to an individual descriptor. Only the cursor is shared.
let FD_READ = 1;
let FD_WRITE = 2;
let FD_RESIZE = 4;
let FD_STAT = 8;
let FD_SEEK = 16;
let FD_SYNC = 32;
let FD_LOOKUP = 64;
let FD_MAP = 128;
struct Handle {
    node: i64 = 0,
    pos: i64 = 0,
    cloexec: bool = false,
    rights: u8 = 0
}
var nodes: Node[33];
var handles: Handle[FD_CAP];

fn permits(fd: i64, need: i64) -> bool {
    return (handles[fd].rights & need) == need;
}

// Avis fd_limit(fd, keep). A new open must pass normal pathname and
// inode checks. Reducing this descriptor cannot affect another task.
fn fd_limit(fd: u64, keep: u64) -> i64 {
    if fd < 3 || fd >= FD_CAP || handles[fd as i64].node == 0 { return -9; }
    if keep > 255 { return -22; }
    let i = fd as i64;
    if !permits(i,keep as i64) { return -1; }
    handles[i].rights = keep as u8;
    return 0;
}

fn lookup(storage_ro: const u8[:], parent: i64, part: const u8[:], count: i64) -> i64 {
    for i in count {
        let n = nodes[i];
        if i == 0 || parent != n.parent || n.width != part.len { continue; }
        var same = true;
        for j in part.len {
            if part[j] != storage_ro[n.label+j] { same = false; break; }
        }
        if same { return i; }
    }
    return -2;
}

fn mount_ro(data: const u8[:]) -> bool {
    if data.len < 12 || data.len > (if stream_boot { MAX_FILE } else if fs_boot { DYN_CAP } else { FS_CAP }) || elf32(data,0) != 0x53465641 ||
       elf32(data,4) != 1 { return false; }
    let total = elf32(data,8);
    if total >= (if dyn_boot || data.len > FS_CAP { nodes.len } else { 8 }) || 12+total*80 > data.len { return false; }
    nodes[0] = Node { kind: 2, .. };
    var offset = 12+total*80;
    for i in total {
        let at = 12+i*80;
        let parent = elf32(data,at);
        let kind = elf32(data,at+4);
        let width = elf32(data,at+8);
        let size = elf32(data,at+12);
        if parent > i || nodes[parent].kind != 2 || kind < 1 || (kind > 3 && kind != 5) ||
           width == 0 || width > 64 || size > data.len-offset { return false; }
        let part = data[at+16..at+16+width];
        for j in width { if part[j] == 0 || part[j] == '/' { return false; } }
        if (part[0] == '.' && (width == 1 || (width == 2 && part[1] == '.'))) ||
           lookup(data,parent,part,i+1) >= 0 { return false; }
        if kind == 2 && size != 0 { return false; }
        if kind == 3 {
            if size == 0 || size >= PATH_CAP { return false; }
            for j in size { if data[offset+j] == 0 { return false; } }
        }
        nodes[i+1] = Node { parent, kind, at+16, width, offset, size };
        offset += size;
    }
    if offset != data.len { return false; }
    fs_count = total+1;
    if stream_boot && !stream_mount(data) { fs_count = 0; return false; }
    return true;
}

fn read_path(buf: const u8[:], address: u64) -> i64 {
    if address < USER_BASE || address >= USER_TOP { return -14; }
    // No reschedule or remap inside this export. Revalidate each page,
    // including a terminator that falls on the next page.
    var i = 0;
    while i < PATH_CAP {
        let src = copy_source(buf,(address as i64)+i);
        if src < 0 { return -14; }
        var span = PAGE-src%PAGE;
        if span > PATH_CAP-i { span = PATH_CAP-i; }
        for j in span {
            pathbuf[i] = buf[src+j];
            if pathbuf[i] == 0 { return if i == 0 { -2 } else { i }; }
            i += 1;
        }
    }
    return -36;
}

fn resolve_path(storage_ro: const u8[:], dir: u64, length: i64) -> i64 {
    return walk_path(storage_ro,dir,length,0);
}

let NO_SYMLINKS = 4;
let BENEATH = 8;
let IN_ROOT = 16;
let NOFOLLOW = 0x20000;

// Pin the initial directory by node index for the whole walk. No process
// switch can occur between pathname validation and use of the selected node.
fn walk_path(storage_ro: const u8[:], dir: u64, length: i64, policy: u64) -> i64 {
    return walk_entry(storage_ro,dir,length,policy,false);
}

// Only AVFS metadata queries can select the final link itself. Open,
// traversal through a link and paths with trailing slash keep normal rules.
fn walk_entry(storage_ro: const u8[:], dir: u64, length: i64, policy: u64, link_itself: bool) -> i64 {
    let beneath = (policy & BENEATH) != 0;
    let rooted = (policy & IN_ROOT) != 0;
    if beneath && pathbuf[0] == '/' { return -18; }
    var current = 0;
    if (pathbuf[0] != '/' || rooted) && dir != 0xffffff9c && dir != ~99 {
        if dir < 3 { return -20; }
        if dir >= FD_CAP || handles[dir as i64].node == 0 { return -9; }
        current = handles[dir as i64].node-1;
        if current >= (if disk_boot { disk_count() } else { fs_count }) || nodes[current].kind != 2 { return -20; }
        if !permits(dir as i64,FD_LOOKUP) { return -13; }
    }
    let anchor = current;
    var links = 0;
    var pos = 0;
    var end = length;
    while pos < end {
        if nodes[current].kind != 2 { return -20; }
        if disk_boot && !allowed(storage_ro,current,1) { return -13; }
        if pathbuf[pos] == '/' { pos += 1; continue; }
        let begin = pos;
        while pos < end && pathbuf[pos] != '/' { pos += 1; }
        if pathbuf[begin] == '.' {
            if pos == begin+1 { continue; }
            if pos == begin+2 && pathbuf[begin+1] == '.' {
                if current == anchor {
                    if beneath { return -18; }
                    if rooted { continue; }
                }
                current = nodes[current].parent;
                continue;
            }
        }
        if pos-begin > 255 { return -36; }
        let id = lookup(storage_ro,current,pathbuf[begin..pos],if disk_boot { disk_count() } else { fs_count });
        if id < 0 { return id; }
        let n = nodes[id];
        if n.kind != 3 { current = id; continue; }
        if pos == end && (policy & 192) == 192 { return -17; }
        if (policy & NO_SYMLINKS) != 0 || (pos == end && (policy & NOFOLLOW) != 0) { return -40; }
        if link_itself && pos == end { return id; }
        links += 1;
        if links > 40 { return -40; }
        let rest = end-pos;
        if n.size+rest >= PATH_CAP { return -36; }
        // memmove the suffix, including any slash after the link.
        for j in rest {
            let k = if n.size > pos { rest-1-j } else { j };
            pathbuf[n.size+k] = pathbuf[pos+k];
        }
        for j in n.size { pathbuf[j] = storage_ro[n.offset+j]; }
        if pathbuf[0] == '/' {
            if beneath { return -18; }
            current = if rooted { anchor } else { 0 };
        }
        pos = 0;
        end = n.size+rest;
    }
    return current;
}

fn ro_open(buf: const u8[:], dir: u64, path: u64, requested: u64, policy: u64) -> i64 {
    // AVFS contains only memory-backed files and directories. O_NOCTTY
    // has no effect and reads cannot block, even with O_NONBLOCK.
    let flags = requested & ~0x900;
    if (flags & ~0x90000) != 0 { return -22; }
    let n = read_path(buf,path);
    if n < 0 { return n; }
    let id = walk_path(buf[fs_start..fs_start+fs_size],dir,n,policy);
    if id < 0 { return id; }
    if (flags & 0x10000) != 0 && nodes[id].kind != 2 { return -20; }
    for i in FD_CAP {
        if i >= 3 && i < fd_ceiling && handles[i].node == 0 && handles[i].pos == 0 {
            let rights = if nodes[id].kind == 2 { FD_LOOKUP | FD_STAT } else { FD_READ | FD_SEEK | FD_STAT | FD_MAP };
            handles[i] = Handle { id+1, 0, (flags & 0x80000) != 0, rights as u8 };
            if stream_boot && id == 1 { handles[i].rights = FD_READ | FD_SEEK | FD_STAT; }
            // The saved flags byte belongs to this read-only descriptor.
            // Keep O_NONBLOCK, O_DIRECTORY and O_NOFOLLOW for F_GETFL.
            disk_flags[i] = (((requested & 0x10800) | (policy & NOFOLLOW)) >> 11) as u8;
            return i;
        }
    }
    return -24;
}

fn ro_io(buf: u8[:], number: u64, fd: u64, b: u64, c: u64) -> i64 {
    if fd < 3 || fd >= FD_CAP { return -9; }
    let i = fd as i64;
    let h = handles[i];
    if h.node == 0 { return -9; }
    if number == 3 { handles[i] = Handle { .. }; return 0; }
    let n = nodes[h.node-1];
    if number == 5 {
        if !permits(i,FD_STAT) { return -13; }
        return ro_stat(buf,h.node-1,b);
    }
    if n.kind == 2 { return -21; }
    if number == 8 {
        if !permits(i,FD_SEEK) { return -13; }
        if c > 2 { return -22; }
        let base = if c == 0 { 0 } else { if c == 1 { h.pos } else { n.size } };
        let delta = b as i64;
        if delta < -base || delta > 0x7ffffffffffffffe-base { return -22; }
        handles[i].pos = base+delta;
        return base+delta;
    }
    if number != 0 || !permits(i,FD_READ) { return -13; }
    if c > 0x7fffffffffffffff { return -22; }
    if c == 0 || h.pos >= n.size { return 0; }
    if stream_boot && h.node == 2 { return -5; }
    let left = n.size-h.pos;
    let count = if c < left as u64 { c as i64 } else { left };
    let storage_ro = buf[fs_start..fs_start+fs_size];
    let start = n.offset+h.pos;
    if copy_out(buf,b,storage_ro[start..start+count]) != 0 { return -14; }
    handles[i].pos += count;
    return count;
}

fn release_files() {
    for i in FD_CAP { handles[i] = Handle { .. }; }
    for i in FD_CAP { disk_flags[i] = 0; }
    for i in pathbuf.len { pathbuf[i] = 0; }
}

fn ro_stat(buf: u8[:], id: i64, address: u64) -> i64 {
    let n = nodes[id];
    var fields: u8[144] = [0; 144];
    put64(fields,8,(id+1) as u64);
    put64(fields,16,1);
    put64(fields,24,if n.kind == 2 { 0x416d } else { if n.kind == 5 { 0x816d } else { 0x81a4 } });
    if n.kind == 3 { put64(fields,24,0xa1ff); }
    put64(fields,48,n.size as u64);
    put64(fields,56,PAGE);
    put64(fields,64,(((n.size+PAGE-1)/PAGE)*8) as u64);
    return copy_out(buf,address,fields);
}

fn avfs_fcntl(p: u8[:], fd: u64, op: u64, value: u64) -> i64 {
    if op > 3 && op != 1030 { return -38; }
    if fd >= FD_CAP { return -9; }
    let i = fd as i64;
    if i < 3 {
        if (stdio_open & (1 << i)) == 0 { return -9; }
        if op != 1 && op != 3 { return -95; }
        return if op == 3 && i != 0 { 1 } else { 0 };
    }
    if handles[i].node == 0 { return -9; }
    if op == 0 || op == 1030 { return duplicate_file(p,i,value,op == 1030); }
    if op == 1 { return if handles[i].cloexec { 1 } else { 0 }; }
    if op == 2 {
        if value > 1 { return -22; }
        handles[i].cloexec = value != 0;
        return 0;
    }
    return 0x8000 | ((disk_flags[i] as i64) << 11);
}

fn avfs_link(buf: u8[:], dir: u64, path: u64, dest: u64, size: u64) -> i64 {
    if size == 0 || size > 0x7fffffff { return -22; }
    let length = read_path(buf,path);
    if length < 0 { return length; }
    let data = buf[fs_start..fs_start+fs_size];
    let id = walk_entry(data,dir,length,0,true);
    if id < 0 { return id; }
    let n = nodes[id];
    if n.kind != 3 { return -22; }
    let count = if size < n.size as u64 { size as i64 } else { n.size };
    if copy_out(buf,dest,data[n.offset..n.offset+count]) != 0 { return -14; }
    return count;
}
