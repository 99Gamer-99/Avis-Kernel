import src.netwait;

// These virtual files use node zero and positions outside the socket table.
// Regular opens still pass all of the filesystem's normal access checks.
let DEV_NULL = 1;
let DEV_RANDOM = 2;
let RESOLVER = 3;
let DNS_CONFIG = "nameserver 10.0.2.3\n";

fn virtual_fd(fd: u64) -> bool {
    if fd < 3 || fd >= FD_CAP { return false; }
    let h = handles[fd as i64];
    return h.node == 0 && h.pos >= DEV_NULL && h.pos <= RESOLVER+DNS_CONFIG.len;
}

fn path_equals(n: i64, text: const u8[:]) -> bool {
    if n != text.len { return false; }
    for j in n { if pathbuf[j] != text[j] { return false; } }
    return true;
}

// Return zero only if the path belongs to the normal filesystem.
fn virtual_open(buf: const u8[:], path: u64, flags: u64) -> i64 {
    let n = read_path(buf,path);
    if n < 0 { return n; }
    var pos = 0;
    if path_equals(n,"/dev/null") { pos = DEV_NULL; }
    if path_equals(n,"/dev/urandom") || path_equals(n,"/dev/random") { pos = DEV_RANDOM; }
    if path_equals(n,"/etc/resolv.conf") { pos = RESOLVER; }
    if pos == 0 { return 0; }
    let mode = flags & 3;
    if mode == 3 || (flags & ~0xa8ec3) != 0 { return -22; }
    if (flags & 192) == 192 { return -17; }
    if pos != DEV_NULL && (mode != 0 || (flags & 512) != 0) { return -13; }
    let fd = net_fd();
    if fd < 0 { return fd; }
    handles[fd] = Handle { 0,pos,(flags & 0x80000) != 0,0 };
    disk_flags[fd] = mode as u8;
    return fd;
}

fn device_io(buf: u8[:], op: u64, fd: i64, ptr: u64, len: u64) -> i64 {
    let pos = handles[fd].pos;
    let mode = disk_flags[fd];
    if op == 3 { handles[fd] = Handle { .. }; disk_flags[fd] = 0; return 0; }
    if op == 72 {
        if ptr == 1 { return if handles[fd].cloexec { 1 } else { 0 }; }
        if ptr == 2 && len <= 1 { handles[fd].cloexec = len != 0; return 0; }
        if ptr == 3 { return 32768+(mode as i64); }
        return -22;
    }
    if op == 5 {
        var st: u8[144] = [0;144];
        put64(st,16,1);
        put64(st,24,if pos >= RESOLVER { 0x8124 } else { if pos == DEV_NULL { 0x21b6 } else { 0x2124 } });
        if pos >= RESOLVER { put64(st,48,DNS_CONFIG.len as u64); }
        else { put64(st,40,if pos == DEV_NULL { 259 } else { 265 }); }
        put64(st,56,4096);
        return copy_out(buf,ptr,st);
    }
    if op == 1 {
        if pos != DEV_NULL || mode == 0 { return -9; }
        if len != 0 && !user_span(buf,ptr,len,false) { return -14; }
        return len as i64;
    }
    if op != 0 || mode == 1 { return -9; }
    if len == 0 || pos == DEV_NULL { return 0; }
    if pos == DEV_RANDOM {
        let size = if len > 256 { 256 } else { len as i64 };
        if !user_span(buf,ptr,size as u64,true) { return -14; }
        var done = 0;
        while done < size {
            let part = if size-done < 16 { size-done } else { 16 };
            let rc = startup_bytes(buf,ptr+(done as u64),part as u64,0);
            if rc < 0 { return if done == 0 { rc } else { done }; }
            done += rc;
        }
        return size;
    }
    let offset = pos-RESOLVER;
    let left = DNS_CONFIG.len-offset;
    if left == 0 { return 0; }
    let count = if len < left as u64 { len as i64 } else { left };
    if copy_out(buf,ptr,DNS_CONFIG[offset..offset+count]) != 0 { return -14; }
    handles[fd].pos += count;
    return count;
}

fn descriptor_ioctl(buf: u8[:], p: u8[:], fd: u64, op: u64, ptr: u64) -> i64 {
    if fd >= FD_CAP { return -9; }
    let i = fd as i64;
    if fd < 3 {
        if (stdio_open & (1<<i)) == 0 { return -9; }
        if console_boot { return terminal_info(buf,fd,op,ptr); }
        // An open raw serial descriptor has no line discipline.
        return -25;
    }
    if !is_socket(fd) {
        if handles[i].node == 0 && !virtual_fd(fd) { return -9; }
        return -25;
    }
    if (task_allow & 16) == 0 { return -1; }
    let at = handles[i].pos;
    if p[at] == 3 { return -25; }
    if op == 0x5421 {
        var arg: u8[4] = [0;4];
        if !net_copy(buf,ptr,arg) { return -14; }
        p[at+14] = if elf32(arg,0) != 0 { 1 } else { 0 };
        return 0;
    }
    if op != 0x541b { return -25; }
    if p[at+3] != 0 { return -22; }
    if !user_span(buf,ptr,4,true) { return -14; }
    var unread = elf16(p,at+8);
    if select_wire(at) {
        let ready = wire_events(p);
        if (ready & 8) != 0 { return flows[selected].failure; }
        unread = flows[selected].unread;
    }
    return if proc_word(buf,ptr,unread) { 0 } else { -14 };
}

extern fn rtc_register(reg: i64) -> i64;
fn rtc_bcd(index: i64) -> i64 {
    let raw = rtc_register(index);
    if (raw & 15) > 9 || raw > 0x99 { return -1; }
    return (raw>>4)*10+(raw & 15);
}

// QEMU's UTC, 24-hour BCD clock. Reject invalid dates and modes.
fn rtc_seconds() -> i64 {
    if (rtc_register(11) & 6) != 2 { return -1; }
    var prior = -1;
    for attempt in 128 {
        if (rtc_register(10) & 128) != 0 { continue; }
        let year = rtc_bcd(9);
        let month = rtc_bcd(8);
        let day = rtc_bcd(7);
        let hour = rtc_bcd(4);
        let minute = rtc_bcd(2);
        let second = rtc_bcd(0);
        if (rtc_register(10) & 128) != 0 { continue; }
        if year < 0 || month < 1 || month > 12 || hour < 0 || hour > 23 ||
           minute < 0 || minute > 59 || second < 0 || second > 59 { return -1; }
        var lengths: i64[12] = [31,28,31,30,31,30,31,31,30,31,30,31];
        if year%4 == 0 { lengths[1] = 29; }
        if day < 1 || day > lengths[month-1] { return -1; }
        var days = 10957+year*365+(year+3)/4+day-1;
        for i in month-1 { days += lengths[i]; }
        let value = days*86400+hour*3600+minute*60+second;
        if prior == value { return value; }
        prior = value;
    }
    return -1;
}

fn realtime(buf: u8[:], ptr: u64) -> i64 {
    let seconds = rtc_seconds();
    if seconds < 0 { return -5; }
    var ts: u8[16] = [0;16];
    put64(ts,0,seconds as u64);
    return copy_out(buf,ptr,ts);
}

// musl stdio uses two iovecs, even on an unbuffered entropy stream.
fn file_vector(buf: u8[:], procs: u8[:], op: u64, fd: u64, ptr: u64, count: u64) -> i64 {
    if count > 16 { return -22; }
    if count == 0 { return 0; }
    var vec: u8[256] = [0;256];
    if !net_copy(buf,ptr,vec[0..16*(count as i64)]) { return -14; }
    var total = 0;
    for i in count as i64 {
        let size = elf64(vec,16*i+8);
        if size == 0 { continue; }
        let dest = elf64(vec,16*i);
        var n = 0;
        if virtual_fd(fd) {
            n = device_io(buf,if op == 19 { 0 } else { 1 },fd as i64,dest,size);
        } else if op == 19 {
            // Keep offset, permissions, media checks and extent reads identical to read(2).
            n = disk_call(buf,procs[DISK_AT..procs.len],0,fd,dest,size,0);
        } else { return -9; }
        if n < 0 { return if total == 0 { n } else { total }; }
        total += n;
        if n as u64 < size { break; }
    }
    return total;
}
