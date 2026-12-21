// AD03: a snapshot occupies half the device. Its first 33 sectors hold
// the header and 32 inodes. Pack data in inode order, so every combination
// of file lengths that fits in one bank has a unique, hole-free layout.
// The legacy bank buffer now holds metadata, link targets, one I/O batch
// and scratch space. Never allocate a buffer the size of a disk.
let DIRECTORY = 33;
let BATCH = 128;
let IO_AT = (DIRECTORY+2*32)*512;
var packed: bool;
var bank_size: i64;
extern fn ata_identify(data: u8&) -> i64;

fn sectors(size: i64) -> i64 { return (size+BLOCK-1)/BLOCK; }
fn link_slot(id: i64) -> i64 { return (DIRECTORY+2*(id-1))*BLOCK; }

fn space_left(id: i64) -> i64 {
    var free = bank_size-DIRECTORY;
    for j in DIRECTORY-1 {
        if j+1 != id { free -= sectors(nodes[j+1].size); }
    }
    return free*BLOCK;
}

// Prove every on-disk offset before conversion or ATA access. Repacking
// writes the very same canonical offsets that the reader requires.
fn extents(data: u8[:], create: bool) -> bool {
    if elf64(data,40) != bank_size as u64 || elf64(data,24) == 0 { return false; }
    var next = DIRECTORY;
    for j in DIRECTORY-1 {
        let k = (j+1)*BLOCK;
        if data[k] == 0 { continue; }
        let size = elf64(data,k+64);
        if size > ((bank_size-next)*BLOCK) as u64 { return false; }
        if data[k] == 3 && size >= PATH_CAP { return false; }
        if create { put64(data,k+72,next as u64); }
        if elf64(data,k+72) != next as u64 { return false; }
        next += sectors(size as i64);
    }
    return true;
}

fn smaller(a: i64, b: i64) -> i64 { return if a < b { a } else { b }; }

// Compare complete sectors including file padding, never unused AD03 space.
// A mismatch still needs validation of the other copy. I/O errors abort.
fn compare_blocks(scratch: u8[:], bytes: const u8[:], count: i64, lba: i64, same: bool&) -> bool {
    var i = 0;
    while i < count*BLOCK {
        let n = smaller(scratch.len,count*BLOCK-i);
        if ata_io(scratch[0],0,lba+i/BLOCK,n/BLOCK) != 0 { return false; }
        for j in n {
            if scratch[j] != bytes[i+j] { same = false; return true; }
        }
        i += n;
    }
    return true;
}

// Same result codes as read_bank. Compare a tied peer during validation
// using the 64 spare sectors after the I/O batch, without extra pages.
fn read_snapshot(data: u8[:], bank: i64, same: bool&) -> i64 {
    let start = bank*bank_size;
    let peer = (1-bank)*bank_size;
    if ata_io(data[0],0,start,DIRECTORY) != 0 { return -5; }
    if elf32(data,32) != crc(data) || !extents(data,false) { return 0; }
    let batch = data[IO_AT..IO_AT+BATCH*BLOCK];
    let scratch = data[IO_AT+BATCH*BLOCK..BANK*BLOCK];
    if same && !compare_blocks(scratch,data,DIRECTORY,peer,same) { return -5; }
    for j in DIRECTORY-1 {
        let k = (j+1)*BLOCK;
        if data[k] == 0 { continue; }
        let size = elf64(data,k+64) as i64;
        let first = elf64(data,k+72) as i64;
        var checksum = 0 as u32;
        var i = 0;
        while i < sectors(size) {
            let n = smaller(BATCH,sectors(size)-i);
            if ata_io(batch[0],0,start+first+i,n) != 0 { return -5; }
            if same && !compare_blocks(scratch,batch,n,peer+first+i,same) { return -5; }
            checksum = crc_more(checksum,batch[0..n*BLOCK]);
            if data[k] == 3 {
                for x in size { data[link_slot(j+1)+x] = batch[x]; }
            }
            i += n;
        }
        if checksum != elf32(data,k+80) { return 0; }
    }
    return if disk_valid(data) { 1 } else { 0 };
}

fn extent_read(buf: u8[:], data: u8[:], offset: i64, dest: u64, count: i64) -> i64 {
    if !user_span(buf,dest,count as u64,true) { return -14; }
    var done = 0;
    while done < count {
        let at = offset+done;
        let skip = at%BLOCK;
        let bytes = smaller(count-done,BATCH*BLOCK-skip);
        if ata_io(data[IO_AT],0,active_bank*bank_size+at/BLOCK,sectors(skip+bytes)) != 0 { return -5; }
        if copy_out(buf,dest+(done as u64),data[IO_AT+skip..IO_AT+skip+bytes]) != 0 { return -14; }
        done += bytes;
    }
    return 0;
}

fn patch_extent(buf: const u8[:], batch: u8[:], start: i64, src: i64, size: i64) -> bool {
    var done = 0;
    while done < size {
        let at = copy_source(buf,src+done);
        if at < 0 { return false; }
        let n = smaller(PAGE-at%PAGE,size-done);
        for i in n { batch[start+done+i] = buf[at+i]; }
        done += n;
    }
    return true;
}

// Only nodes[] describes the current bank until all copies have finished.
// Cover holes and the partial final sector with zeroes, including after shrink.
fn write_snapshot(buf: const u8[:], data: u8[:], id: i64, pos: i64, src: i64, len: i64) -> bool {
    let gen = elf64(data,24);
    if gen == ~0 || !extents(data,true) { return false; }
    let start = (1-active_bank)*bank_size;
    let batch = data[IO_AT..IO_AT+BATCH*BLOCK];
    for j in DIRECTORY-1 {
        let k = (j+1)*BLOCK;
        if data[k] == 0 { continue; }
        let old = nodes[j+1];
        let size = elf64(data,k+64) as i64;
        let first = elf64(data,k+72) as i64;
        var checksum = 0 as u32;
        var i = 0;
        while i < sectors(size) {
            let n = smaller(BATCH,sectors(size)-i);
            let at = i*BLOCK;
            if data[k] == 3 {
                let link = link_slot(j+1);
                for x in size { batch[x] = data[link+x]; }
                for x in n*BLOCK-size { batch[size+x] = 0; }
            } else {
                let keep = smaller(smaller(old.size,size)-at,n*BLOCK);
                let lo = if at > pos { at } else { pos };
                let hi = if id == j+1 { smaller(at+n*BLOCK,pos+len) } else { at };
                // Skip old sectors only when every retained byte is replaced.
                // A failed patch aborts publication before this batch is sent.
                let covered = lo == at && hi >= at+keep;
                if keep > 0 && !covered &&
                   ata_io(batch[0],0,active_bank*bank_size+old.offset/BLOCK+i,sectors(keep)) != 0 {
                    return false;
                }
                var valid = if keep > 0 { keep } else { 0 };
                if lo <= at+valid && hi > at+valid { valid = hi-at; }
                for x in n*BLOCK-valid { batch[valid+x] = 0; }
                if hi > lo && !patch_extent(buf,batch,lo-at,src+(lo-pos),hi-lo) { return false; }
            }
            checksum = crc_more(checksum,batch[0..n*BLOCK]);
            if ata_io(batch[0],1,start+first+i,n) != 0 { return false; }
            i += n;
        }
        put64(data,k+80,checksum);
    }
    if !disk_valid(data) { return false; }
    put64(data,24,gen+1);
    let seal = crc(data);
    for j in 4 { data[32+j] = (seal >> (8*j)) as u8; }
    // ata_io flushes each batch. Publish exactly one sector last.
    if ata_io(data[BLOCK],1,start+1,DIRECTORY-1) != 0 ||
       ata_io(data[0],1,start,1) != 0 { return false; }
    active_bank = 1-active_bank;
    return true;
}

fn snapshot_commit(buf: const u8[:], data: u8[:], id: i64, pos: i64, src: i64, len: i64) -> i64 {
    if write_snapshot(buf,data,id,pos,src,len) { return 0; }
    mounted = false;
    return -5;
}

// The ELF loader retains its separate 16 MiB policy. Only the chosen file
// is staged, in supervisor-only RAM. The syscall exit path wipes this alias.
fn stage_extent(buf: u8[:], states: u8[:], data: const u8[:], id: i64) -> i64 {
    let node = nodes[id];
    if node.size > MAX_FILE { return -8; }
    if !reserve_alias(buf,states,(node.size+PAGE-1)/PAGE) { return -12; }
    var i = 0;
    var sum = 0 as u32;
    while i < sectors(node.size) {
        let n = smaller(BATCH,sectors(node.size)-i);
        let at = TMP_AT+i*BLOCK;
        if ata_io(buf[at],0,active_bank*bank_size+node.offset/BLOCK+i,n) != 0 { return -5; }
        sum = crc_more(sum,buf[at..at+n*BLOCK]);
        i += n;
    }
    return if sum == elf32(data,id*BLOCK+80) { 0 } else { -5 };
}
