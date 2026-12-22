// A read-only SquashFS v4 reader for Type 2 packages. Metadata references
// are (compressed block offset, uncompressed offset), not byte offsets.
var inode_table: i64;
var directory_table: i64;
var fragments: i64;
var fragment_table: i64;
var root: i64;
var records: i64;
var ids: i64;
var next_meta: i64;
var meta_limit: i64;
var cursor: i64;
var available: i64;
var data_pos: i64;
var file_bytes: i64;
var fragment: i64;
var frag_offset: i64;

fn superblock(head: const u8[:]) -> bool {
    if le(head,0,4) != 0x464c457f || le(head,4,2) != 258 || le(head,18,2) != 62 ||
       (le(head,16,2) != 2 && le(head,16,2) != 3) { return false; }
    let section = le(head,40,8);
    let n = le(head,60,2);
    if n == 0 && section == 0 { base = 4096; }
    else {
        if section < 64 || le(head,58,2) != 64 || n == 0 || section > length-64*n { return false; }
        base = section+64*n;
    }
    extent = length-base;
    var sb: u8[96] = [0;96];
    if !read_at(0,sb) || le(sb,0,4) != 0x73717368 || le(sb,28,4) != 4 { return false; }
    let bits = le(sb,22,2);
    block_size = le(sb,12,4);
    if bits < 12 || bits > 20 || (1 << bits) != block_size { return false; }
    codec = le(sb,20,2);
    if codec != 6 && codec != 1 && codec != 4 { return false; }
    let used = le(sb,40,8);
    if used < 96 || used > extent { return false; }
    extent = used;
    records = le(sb,4,4);
    fragments = le(sb,16,4);
    fragment_table = le(sb,80,8);
    root = le(sb,32,8);
    inode_table = le(sb,64,8);
    directory_table = le(sb,72,8);
    if records < 2 || root < 0 || inode_table < 96 || inode_table >= directory_table ||
       directory_table >= extent || fragments > records { return false; }
    if fragments != 0 && (fragment_table <= directory_table ||
       fragment_table > extent-((fragments+511)/512)*8) { return false; }
    directory_end = extent;
    ids = le(sb,26,2);
    let exports = le(sb,88,8);
    if !after_directory(le(sb,48,8),(ids+2047)/2048) { return false; }
    if exports != -1 && !after_directory(exports,(records+1023)/1024) { return false; }
    if fragments != 0 && !after_directory(fragment_table,(fragments+511)/512) { return false; }
    return true;
}
// AVFS supplies just one read-only descriptor. A member number is only
// meaningful in this index. No string from the package becomes an OS path.
// One row per inode: hard links, duplicate names and directory cycles are
// rejected. The name arena is sized from the checked inode count.
let INDEX_MAX = 4096;
let MAX_CELLS = 131072;
let META = 8192;
let DATA_START = 3*META;
var directory_end: i64;
var member_count: i64;
var name_start: i64;
var cells: i64;
var quota: bool;
struct Member {
    reference: i64 = 0,
    inode: u16 = 0,
    parent: u16 = 0,
    chain: u16 = 0,
    width: u16 = 0,
    kind: u8 = 0,
    depth: u8 = 0
}
// The private mapping is zeroed by mmap. Member rows (18 bytes), one
// visited byte per inode number and two 16-bit hash heads per row share
// the tail. IDs start at one and are checked before indexing.
var row_start: i64;
var seen_start: i64;
var hash_start: i64;
fn put_word(tmp: u8[:], at: i64, v: i64) {
    tmp[at] = (v & 255) as u8;
    tmp[at+1] = (v >> 8) as u8;
}
fn member(tmp: const u8[:], id: i64) -> Member {
    let at = row_start+18*(id-1);
    return Member { le(tmp,at,8),le(tmp,at+8,2) as u16,le(tmp,at+10,2) as u16,
        le(tmp,at+12,2) as u16,le(tmp,at+14,2) as u16,tmp[at+16],tmp[at+17] };
}
fn store_member(tmp: u8[:], id: i64, row: Member) {
    let at = row_start+18*(id-1);
    for i in 8 { tmp[at+i] = ((row.reference >> (8*i)) & 255) as u8; }
    put_word(tmp,at+8,row.inode);
    put_word(tmp,at+10,row.parent);
    put_word(tmp,at+12,row.chain);
    put_word(tmp,at+14,row.width);
    tmp[at+16] = row.kind;
    tmp[at+17] = row.depth;
}

// Bound the directory stream by the first following metadata block, not
// the end of the image. The index itself contains absolute 64-bit offsets.
fn after_directory(index: i64, pages: i64) -> bool {
    var ptr: u8[8] = [0;8];
    if pages < 1 || index <= directory_table || index > extent-8*pages ||
       !read_at(index,ptr) { return false; }
    let start = le(ptr,0,8);
    if start <= directory_table || start >= index { return false; }
    if start < directory_end { directory_end = start; }
    return true;
}

// Separate directory and inode caches avoid rereading and inflating a
// whole metadata block once per child. Never reuse a different table's page.
struct MetaPage {
    address: i64 = 0,
    limit: i64 = 0,
    after: i64 = 0,
    size: i64 = 0
}
var cached: MetaPage[2];
var slot: i64;
fn load_meta(tmp: u8[:]) -> bool {
    var prefix: u8[2] = [0;2];
    let addr = next_meta;
    if addr < 96 || addr > meta_limit-2 { return false; }
    cursor = 0;
    let page = cached[slot];
    if page.address == addr && page.limit == meta_limit {
        available = page.size;
        next_meta = page.after;
        return true;
    }
    if !read_at(addr,prefix) { return false; }
    let field = le(prefix,0,2);
    let size = field & 32767;
    let pos = addr+2;
    if size == 0 || size > META || pos > meta_limit-size { return false; }
    next_meta = pos+size;
    let start = slot*META;
    cached[slot].size = 0;
    cached[slot].address = 0;
    if (field & 32768) != 0 {
        available = size;
        if !read_at(pos,tmp[start..start+size]) { return false; }
    } else {
        if !read_at(pos,tmp[2*META..2*META+size]) { return false; }
        available = decode(tmp[start..start+META],tmp[2*META..2*META+size]);
        if available <= 0 || available > META { return false; }
    }
    cached[slot] = MetaPage { addr,meta_limit,next_meta,available };
    return true;
}
fn seek_meta(tmp: u8[:], table: i64, limit: i64, rel: i64, skip: i64) -> bool {
    if rel < 0 || rel >= limit-table || skip < 0 || skip >= META { return false; }
    slot = if table == inode_table { 0 } else { 1 };
    next_meta = table+rel;
    meta_limit = limit;
    if !load_meta(tmp) || skip >= available { return false; }
    cursor = skip;
    return true;
}
fn take(tmp: u8[:], dst: u8[:]) -> bool {
    var at = 0;
    while at < dst.len {
        if cursor == available && !load_meta(tmp) { return false; }
        let count = if available-cursor < dst.len-at { available-cursor } else { dst.len-at };
        let start = slot*META+cursor;
        for i in count { dst[at+i] = tmp[start+i]; }
        at += count;
        cursor += count;
    }
    return true;
}

fn name_bucket(parent: i64, name: const u8[:]) -> i64 {
    var h = parent;
    for i in name.len { h = (h*131+name[i]) & 8191; }
    return hash_start+2*(h%(2*records));
}
fn lookup_member(tmp: const u8[:], parent: i64, name: const u8[:]) -> i64 {
    var item = le(tmp,name_bucket(parent,name),2);
    while item != 0 {
        let row = member(tmp,item);
        if row.parent == parent && row.width == name.len {
            let start = name_start+(item-2)*256;
            var equal = true;
            for i in name.len { if tmp[start+i] != name[i] { equal = false; break; } }
            if equal { return item; }
        }
        item = row.chain;
    }
    return 0;
}

fn inode_header(tmp: u8[:], id: i64, node: u8[:]) -> bool {
    let row = member(tmp,id);
    let address = row.reference;
    if !seek_meta(tmp,inode_table,directory_table,address >> 16,address & 65535) ||
       !take(tmp,node[0..16]) { return false; }
    if le(node,4,2) >= ids || le(node,6,2) >= ids { return false; }
    let actual = le(node,0,2);
    let number = le(node,12,4);
    if id == 1 {
        if number < 1 || number > records { return false; }
        put_word(tmp,row_start+8,number);
        tmp[seen_start+number-1] = 1;
    } else if number != row.inode { return false; }
    return actual == row.kind || actual == (row.kind as i64)+7;
}

fn directory(tmp: u8[:], id: i64, node: u8[:]) -> bool {
    if !take(tmp,node[16..32]) { return false; }
    var size = le(node,24,2);
    var start = le(node,16,4);
    var skip = le(node,26,2);
    var parent = le(node,28,4);
    if le(node,0,2) == 8 {
        if !take(tmp,node[32..40]) { return false; }
        start = le(node,24,4);
        size = le(node,20,4);
        skip = le(node,34,2);
    }
    if id != 1 && parent != member(tmp,member(tmp,id).parent).inode { return false; }
    if size == 3 { return true; }
    // At most one 12-byte group and one 8+256 byte entry per child.
    if size < 3 || size-3 > (records-member_count)*276 ||
       !seek_meta(tmp,directory_table,directory_end,start,skip) { return false; }
    var left = size-3;
    var name: u8[256] = [0;256];
    while left > 0 {
        if left < 12 || !take(tmp,node[0..12]) { return false; }
        left -= 12;
        let count = 1+le(node,0,4);
        let pos = le(node,4,4);
        let first_id = le(node,8,4);
        if count > 256 || count > records-member_count || pos >= directory_table-inode_table {
            return false;
        }
        for k in count {
            if left < 8 || !take(tmp,node[0..8]) { return false; }
            left -= 8;
            let offset = le(node,0,2);
            let delta = le(node,2,2);
            let number = first_id+delta-(if delta >= 32768 { 65536 } else { 0 });
            let kind = le(node,4,2);
            let len = 1+le(node,6,2);
            if number < 1 || number > records || tmp[seen_start+number-1] != 0 || offset >= META ||
               kind < 1 || kind > 3 || len > left || len > name.len ||
               !take(tmp,name[0..len]) { return false; }
            left -= len;
            if name[0] == '.' && (len == 1 || (len == 2 && name[1] == '.')) { return false; }
            for j in len { if name[j] == 0 || name[j] == '/' { return false; } }
            if lookup_member(tmp,id,name[0..len]) != 0 { return false; }
            if member(tmp,id).depth >= 64 { quota = true; return false; }
            let hash = name_bucket(id,name[0..len]);
            member_count += 1;
            let dst = name_start+(member_count-2)*256;
            for j in len { tmp[dst+j] = name[j]; }
            store_member(tmp,member_count,Member { (pos << 16)+offset,number as u16,id as u16,
                le(tmp,hash,2) as u16,len as u16,kind as u8,member(tmp,id).depth+1 });
            put_word(tmp,hash,member_count);
            tmp[seen_start+number-1] = 1;
        }
    }
    return true;
}

// Resolve inside the index, including links in intermediate directories.
// Rebase a relative target at its own parent. Never pop above the root.
// Expansions are iterative and have a common byte and hop budget.
fn link_target(tmp: u8[:], id: i64, path: u8[:]) -> i64 {
    var node: u8[24] = [0;24];
    if !inode_header(tmp,id,node) { return 0; }
    let kind = le(node,0,2);
    if kind == 3 || kind == 10 {
        if !take(tmp,node[16..24]) { return 0; }
        let size = le(node,20,4);
        if size == 0 || size > path.len || !take(tmp,path[0..size]) || path[0] == '/' { return 0; }
        for i in size { if path[i] == 0 { return 0; } }
        return size;
    }
    return 0;
}
fn resolve_member(tmp: u8[:], parent: i64, part: const u8[:]) -> i64 {
    var path: u8[1024] = [0;1024];
    var link: u8[1024] = [0;1024];
    var n = part.len;
    if n == 0 || n > path.len { return 0; }
    for i in n { path[i] = part[i]; }
    var at = parent;
    var start = 0;
    var hops = 0;
    while start < n {
        var end = start;
        while end < n && path[end] != '/' { end += 1; }
        let width = end-start;
        if width == 0 || width > 256 || member(tmp,at).kind != 1 { return 0; }
        if width == 2 && path[start] == '.' && path[start+1] == '.' {
            if at == 1 { return 0; }
            at = member(tmp,at).parent;
        } else if width != 1 || path[start] != '.' {
            let item = lookup_member(tmp,at,path[start..end]);
            if item == 0 { return 0; }
            if member(tmp,item).kind == 3 {
                if hops >= 16 { return 0; }
                hops += 1;
                let size = link_target(tmp,item,link);
                if size == 0 || n-end > path.len-size { return 0; }
                for j in n-end { link[size+j] = path[end+j]; }
                n = size+(n-end);
                for j in n { path[j] = link[j]; }
                start = 0;
                continue;
            }
            at = item;
        }
        if end == n { return at; }
        start = end+1;
    }
    return 0;
}

fn file_header(tmp: u8[:], node: u8[:]) -> bool {
    if !take(tmp,node[16..32]) { return false; }
    if le(node,0,2) == 2 {
        data_pos = le(node,16,4);
        fragment = le(node,20,4);
        frag_offset = le(node,24,4);
        file_bytes = le(node,28,4);
    } else if le(node,0,2) == 9 {
        if !take(tmp,node[32..56]) { return false; }
        data_pos = le(node,16,8);
        file_bytes = le(node,24,8);
        fragment = le(node,44,4);
        frag_offset = le(node,48,4);
    } else { return false; }
    if file_bytes < 0 || data_pos < 0 || data_pos > inode_table { return false; }
    let tail = file_bytes%block_size;
    return fragment == 0xffffffff || (fragment < fragments && tail != 0 && frag_offset <= block_size-tail);
}
fn valid_block(pos: i64, field: i64) -> bool {
    let size = field & 0xffffff;
    return pos >= 96 && size > 0 && size <= block_size &&
       field < 0x2000000 && pos <= inode_table-size;
}
fn fragment_info(tmp: u8[:], cell: u8[:]) -> bool {
    let page = fragment/512;
    if !read_at(fragment_table+8*page,cell[0..8]) { return false; }
    let address = le(cell,0,8);
    if address < directory_end || address >= fragment_table ||
       !seek_meta(tmp,address,fragment_table,0,(fragment%512)*16) ||
       available-cursor < cell.len || !take(tmp,cell) ||
       !valid_block(le(cell,0,8),le(cell,8,4)) { return false; }
    let field = le(cell,8,4);
    return (field & 0x1000000) == 0 || frag_offset+file_bytes%block_size <= (field & 0xffffff);
}
// Walk the size arrays before dispatch, without inflating unrelated files.
// Zero cells describe holes and consume no input. Keep the work bounded
// even when a short compressed metadata stream describes a very large file.
fn file_layout(tmp: u8[:]) -> bool {
    var count = file_bytes/block_size;
    if file_bytes%block_size != 0 && fragment == 0xffffffff { count += 1; }
    if count > MAX_CELLS-cells { quota = true; return false; }
    cells += count;
    var cell: u8[16] = [0;16];
    var pos = data_pos;
    for i in count {
        if !take(tmp,cell[0..4]) { return false; }
        let field = le(cell,0,4);
        if field != 0 {
            if !valid_block(pos,field) { return false; }
            let size = field & 0xffffff;
            let left = file_bytes-i*block_size;
            let expected = if left < block_size { left } else { block_size };
            if (field & 0x1000000) != 0 && size != expected { return false; }
            pos += size;
        }
    }
    return fragment == 0xffffffff || fragment_info(tmp,cell);
}

fn build_index(tmp: u8[:]) -> bool {
    member_count = 1;
    store_member(tmp,1,Member { reference: root, kind: 1, .. });
    var node: u8[56] = [0;56];
    for i in records {
        let id = i+1;
        if id > member_count || !inode_header(tmp,id,node) { return false; }
        if member(tmp,id).kind == 1 {
            if !directory(tmp,id,node) { return false; }
        } else if member(tmp,id).kind == 2 {
            if !file_header(tmp,node) || !file_layout(tmp) { return false; }
        }
    }
    return member_count == records;
}

fn validate_links(tmp: u8[:]) -> bool {
    // Validate links even if they are not on the AppRun path. A name
    // appears only after its parent and cannot be replaced while resolving.
    var name: u8[256] = [0;256];
    for i in records-1 {
        let id = i+2;
        if member(tmp,id).kind != 3 { continue; }
        let len = member(tmp,id).width as i64;
        for j in len { name[j] = tmp[name_start+i*256+j]; }
        if resolve_member(tmp,member(tmp,id).parent,name[0..len]) == 0 { return false; }
    }
    return true;
}

// Leave the decoder positioned at the first block descriptor. The caller
// can stream this member with next_block without a host path or FUSE.
fn open_member(tmp: u8[:], path: const u8[:], executable: bool) -> bool {
    let id = resolve_member(tmp,1,path);
    var node: u8[56] = [0;56];
    if id == 0 || member(tmp,id).kind != 2 || !inode_header(tmp,id,node) { return false; }
    let mode = le(node,2,2);
    if executable && ((mode & 73) == 0 || (mode & 3072) != 0) { return false; }
    return file_header(tmp,node);
}

fn data_block(pos: i64, field: i64, src: u8[:], dst: u8[:]) -> i64 {
    let size = field & 0xffffff;
    if !valid_block(pos,field) { return -1; }
    if (field & 0x1000000) != 0 {
        if !read_at(pos,dst[0..size]) { return -1; }
        return size;
    }
    if !read_at(pos,src[0..size]) { return -1; }
    return decode(dst,src[0..size]);
}

fn next_block(tmp: u8[:], at: i64) -> i64 {
    if at < 0 || at >= file_bytes || at%block_size != 0 { return -1; }
    let data = tmp[DATA_START..DATA_START+block_size];
    let out = tmp[DATA_START+block_size..name_start];
    let left = file_bytes-at;
    var cell: u8[16] = [0;16];
    if left < block_size && fragment != 0xffffffff {
        if !fragment_info(tmp,cell) { return -1; }
        let len = data_block(le(cell,0,8),le(cell,8,4),data,out);
        if len < left || frag_offset > len-left { return -1; }
        if frag_offset != 0 { for i in left { out[i] = out[i+frag_offset]; } }
        return left;
    }
    if !take(tmp,cell[0..4]) { return -1; }
    let field = le(cell,0,4);
    let count = if left < block_size { left } else { block_size };
    if field == 0 {
        for i in count { out[i] = 0; }
        return count;
    }
    if data_block(data_pos,field,data,out) != count { return -1; }
    data_pos += field & 0xffffff;
    return count;
}
