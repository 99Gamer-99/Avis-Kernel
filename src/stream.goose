// Explicit console profile. Only the first AVFS record can describe the
// separate, read-only ATA input. Its 8-byte payload holds the exact EOF,
// independent of the sector padding. No file offsets are mapped into AVFS.
let EXEC_BUFFER = 0x4170;
var stream_boot: bool;

fn stream_mount(data: const u8[:]) -> bool {
    if fs_count < 2 || nodes[1].kind != 1 || nodes[1].size != 8 ||
       nodes[1].width != 5 || lookup(data,0,"input",fs_count) != 1 { return false; }
    var identify: u8[512] = [0;512];
    let capacity = ata_identify(identify[0]);
    let bytes = elf64(data,nodes[1].offset);
    if capacity < 8 || bytes > (capacity*BLOCK) as u64 { return false; }
    if capacity > 8 && bytes <= ((capacity-1)*BLOCK) as u64 { return false; }
    nodes[1].size = bytes as i64;
    return true;
}

// A bounded short read. Neither a user pointer nor the pad after EOF
// reaches the ATA driver. The descriptor cursor is shared after success.
fn stream_read(buf: u8[:], scratch: u8[:], fd: i64, dest: u64, amount: u64) -> i64 {
    let pos = handles[fd].pos;
    if !permits(fd,FD_READ) { return -13; }
    if amount > 0x7fffffffffffffff { return -22; }
    if pos >= nodes[1].size || amount == 0 { return 0; }
    let skip = pos%BLOCK;
    let count = smaller(smaller(amount as i64,nodes[1].size-pos),BATCH*BLOCK-skip);
    if !user_span(buf,dest,count as u64,true) { return -14; }
    if ata_io(scratch[0],0,pos/BLOCK,sectors(skip+count)) != 0 { return -5; }
    if copy_out(buf,dest,scratch[skip..skip+count]) != 0 { return -14; }
    handles[fd].pos += count;
    return count;
}

// Only a console child in the opt-in profile can supply an ELF image.
// Copy before validating, then use the ordinary transactional exec path.
fn stage_program(buf: u8[:], states: u8[:], address: u64, size: u64) -> i64 {
    if size < 64 || size > MAX_FILE { return -8; }
    if !user_span(buf,address,size,false) { return -14; }
    let length = size as i64;
    if !reserve_alias(buf,states,(length+PAGE-1)/PAGE) { return -12; }
    var pos = 0;
    while pos < length {
        let off = copy_source(buf,(address as i64)+pos);
        if off < 0 { return -14; }
        let count = smaller(PAGE-off%PAGE,length-pos);
        if count == PAGE { proc_copy(buf[TMP_AT+pos],buf[off]); }
        else { for j in count { buf[TMP_AT+pos+j] = buf[off+j]; } }
        pos += count;
    }
    return 0;
}

fn stream_interpreter(file: const u8[:]) -> bool {
    if file.len < 64 || elf16(file,16) != 2 || elf16(file,54) != 56 { return false; }
    let off = elf64(file,32);
    let count = elf16(file,56);
    if count > MAX_PH || off > file.len as u64 || 56*count > file.len-(off as i64) { return false; }
    for j in count {
        if elf32(file,(off as i64)+56*j) == 3 { return true; }
    }
    return false;
}
