// A read-only SquashFS v4 reader for the root AppRun. Metadata references
// are (compressed block offset, uncompressed offset), not byte offsets.
var inode_table: i64;
var directory_table: i64;
var fragments: i64;
var fragment_table: i64;
var root: i64;
var records: i64;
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
    return true;
}
fn load_meta(tmp: u8[:]) -> bool {
    var prefix: u8[2] = [0;2];
    if next_meta > meta_limit-2 || !read_at(next_meta,prefix) { return false; }
    let field = le(prefix,0,2);
    let size = field & 32767;
    if size <= 0 || size > META || next_meta+2 > meta_limit-size { return false; }
    let pos = next_meta+2;
    next_meta = pos+size;
    cursor = 0;
    if (field & 32768) != 0 {
        available = size;
        return read_at(pos,tmp[0..size]);
    }
    if !read_at(pos,tmp[META..META+size]) { return false; }
    available = decode(tmp[0..META],tmp[META..META+size]);
    return available > 0 && available <= META;
}
fn seek_meta(tmp: u8[:], table: i64, limit: i64, rel: i64, skip: i64) -> bool {
    if rel < 0 || rel >= limit-table || skip < 0 || skip >= META { return false; }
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
        for i in count { dst[at+i] = tmp[cursor+i]; }
        at += count;
        cursor += count;
    }
    return true;
}
// A component lookup never reaches the host or an Avis path. It leaves the
// metadata cursor at the body, after the common 16-byte inode header.
fn child(tmp: u8[:], node: u8[:], part: const u8[:]) -> bool {
    if part.len < 1 || part.len > 256 || (part[0] == '.' &&
       (part.len == 1 || (part.len == 2 && part[1] == '.'))) { return false; }
    for i in part.len { if part[i] == 0 { return false; } }
    if !take(tmp,node[16..32]) { return false; }
    let kind = le(node,0,2);
    var size = le(node,24,2);
    var start = le(node,16,4);
    var skip = le(node,26,2);
    if kind == 8 {
        if !take(tmp,node[32..40]) { return false; }
        start = le(node,24,4);
        size = le(node,20,4);
        skip = le(node,34,2);
    } else if kind != 1 { return false; }
    if size < 3 || !seek_meta(tmp,directory_table,extent,start,skip) { return false; }
    var left = size-3;
    var found = -1;
    var offset = 0;
    var expected = 0;
    var name: u8[256] = [0;256];
    while left > 0 {
        if left < 12 || !take(tmp,node[0..12]) { return false; }
        left -= 12;
        let count = 1+le(node,0,4);
        let pos = le(node,4,4);
        if count > 256 { return false; }
        for i in count {
            if left < 8 || !take(tmp,node[0..8]) { return false; }
            left -= 8;
            let len = 1+le(node,6,2);
            if len > left || len > name.len || !take(tmp,name[0..len]) { return false; }
            left -= len;
            if len != part.len { continue; }
            var equal = true;
            for j in len { if part[j] != name[j] { equal = false; break; } }
            if equal {
                if found >= 0 { return false; }
                expected = le(node,4,2);
                found = pos;
                offset = le(node,0,2);
            }
        }
    }
    if found < 0 || !seek_meta(tmp,inode_table,directory_table,found,offset) ||
       !take(tmp,node[0..16]) { return false; }
    let actual = le(node,0,2);
    return expected >= 1 && expected <= 3 && (actual == expected || actual == expected+7);
}

fn root_inode(tmp: u8[:], node: u8[:]) -> bool {
    return seek_meta(tmp,inode_table,directory_table,root >> 16,root & 65535) &&
        take(tmp,node[0..16]);
}

fn entry(tmp: u8[:]) -> bool {
    var node: u8[56] = [0;56];
    if !root_inode(tmp,node) || !child(tmp,node,"AppRun") { return false; }
    let kind = le(node,0,2);
    if kind == 3 || kind == 10 {
        if !take(tmp,node[16..24]) { return false; }
        let size = le(node,20,4);
        var path: u8[1024] = [0;1024];
        if size == 0 || size > path.len || !take(tmp,path[0..size]) ||
           path[0] == '/' || !root_inode(tmp,node) { return false; }
        var start = if size >= 2 && path[0] == '.' && path[1] == '/' { 2 } else { 0 };
        while start < size {
            var end = start;
            while end < size && path[end] != '/' { end += 1; }
            if !child(tmp,node,path[start..end]) { return false; }
            if end == size { break; }
            let next = le(node,0,2);
            if (next != 1 && next != 8) || end+1 == size { return false; }
            start = end+1;
        }
    }
    if !take(tmp,node[16..32]) { return false; }
    let mode = le(node,2,2);
    if (mode & 73) == 0 || (mode & 3072) != 0 { return false; }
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
    if file_bytes <= 0 || data_pos < 0 || data_pos > inode_table { return false; }
    return fragment == 0xffffffff || (fragment < fragments && file_bytes%block_size != 0);
}

fn data_block(pos: i64, field: i64, src: u8[:], dst: u8[:]) -> i64 {
    let size = field & 0xffffff;
    if pos < 96 || size == 0 || size > block_size || field >= 0x2000000 ||
       pos > inode_table-size { return -1; }
    if (field & 0x1000000) != 0 {
        if !read_at(pos,dst[0..size]) { return -1; }
        return size;
    }
    if !read_at(pos,src[0..size]) { return -1; }
    return decode(dst,src[0..size]);
}

fn next_block(tmp: u8[:], at: i64) -> i64 {
    let data = tmp[2*META..2*META+block_size];
    let out = tmp[2*META+block_size..tmp.len];
    let left = file_bytes-at;
    var cell: u8[16] = [0;16];
    if left < block_size && fragment != 0xffffffff {
        if !read_at(fragment_table+8*(fragment/512),cell[0..8]) { return -1; }
        let address = le(cell,0,8);
        if address < directory_table || address >= fragment_table ||
           !seek_meta(tmp,address,fragment_table,0,(fragment%512)*16) || !take(tmp,cell) { return -1; }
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
