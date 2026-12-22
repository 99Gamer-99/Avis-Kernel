import src.localnet;

// Linux x86-64 pollfd records. Negative descriptors are ignored.
// Network readiness advances connect, ACK, retransmission and FIN state.
fn fd_events(p: u8[:], fd: i64) -> i64 {
    if fd >= FD_CAP { return 32; }
    if fd < 3 {
        if (stdio_open & (1<<fd)) == 0 { return 32; }
        return if fd == 0 { 0 } else { 4 };
    }
    if !is_socket(fd as u64) {
        return if handles[fd].node != 0 || handles[fd].pos != 0 { 5 } else { 32 };
    }
    if (task_allow & 16) == 0 { return -1; }
    let at = handles[fd].pos;
    if p[at] == 3 {
        let value = elf64(p,at+32);
        return if value == 0 { 4 } else { if value == ~1 { 1 } else { 5 } };
    }
    if select_wire(at) { return wire_events(p); }
    if p[at+3] != 0 { return if p[at+10] != 0 { 1 } else { 0 }; }
    var ready = if elf16(p,at+8) != 0 { 1 } else { 0 };
    let peer = p[at+2] as i64;
    if p[at+11] != 0 || p[at+17] != 0 {
        ready |= 8193;
        if peer == 0 || p[at+18] != 0 { ready |= 16; }
    }
    if p[at] == 2 || (peer != 0 && p[at+18] == 0 && p[endpoint(peer)+17] == 0 &&
       elf16(p,endpoint(peer)+8) == 0) { ready |= 4; }
    return ready;
}

fn wait_fds(p: u8[:], list: u8[:], ticks: u64) -> i64 {
    let start = nic_ticks();
    loop {
        var count = 0;
        for i in list.len/8 {
            let at = 8*i;
            let fd = elf32(list,at);
            var ready = 0;
            if fd < 0x80000000 {
                let bits = fd_events(p,fd);
                if bits < 0 { return bits; }
                ready = bits & (elf16(list,at+4) | 56);
            }
            short_store(list,at+6,ready);
            if ready != 0 { count += 1; }
        }
        if count > 0 || nic_ticks()-start >= ticks { return count; }
        if !wire_pause() { return -11; }
    }
}

fn net_poll(buf: u8[:], p: u8[:], ptr: u64, n: u64, ms: u64) -> i64 {
    if n > FD_CAP { return -22; }
    var records: u8[8*FD_CAP] = [0;8*FD_CAP];
    let list = records[0..8*(n as i64)];
    if n != 0 && (!net_copy(buf,ptr,list) || !user_span(buf,ptr,n*8,true)) { return -14; }
    let ticks = if (ms & 0x80000000) != 0 { 0xffffffff as u64 } else { ((ms & 0xffffffff)+9)/10 };
    let result = wait_fds(p,list,ticks);
    if result >= 0 && n != 0 && copy_out(buf,ptr,list) != 0 { return -14; }
    return result;
}

// FD_CAP fits one unsigned long. Only fetch the first word from each set.
fn net_select(buf: u8[:], p: u8[:], n: u64, rd: u64, wr: u64, ex: u64, tv: u64) -> i64 {
    if n > FD_CAP { return -22; }
    var ts: u8[16] = [0;16];
    var ticks = 0xffffffff as u64;
    if tv != 0 {
        if !net_copy(buf,tv,ts) || !user_span(buf,tv,16,true) { return -14; }
        if elf64(ts,0) > 0x7fffffff || elf64(ts,8) >= 1000000 { return -22; }
        ticks = elf64(ts,0)*100+(elf64(ts,8)+9999)/10000;
    }
    var records: u8[8*FD_CAP] = [0;8*FD_CAP];
    var sets: u64[3] = [rd,wr,ex];
    var mask: u8[8] = [0;8];
    var want: i64[3] = [1,4,2];
    let count = n as i64;
    for k in 3 {
        if sets[k] == 0 || count == 0 { continue; }
        if !net_copy(buf,sets[k],mask) || !user_span(buf,sets[k],8,true) { return -14; }
        for i in count {
            if (elf64(mask,0) & ((1 as u64)<<i)) != 0 { records[8*i+4] |= want[k] as u8; }
        }
    }
    for i in count {
        if records[8*i+4] == 0 { records[8*i+3] = 255; }
        else { records[8*i] = i as u8; }
    }
    let start = nic_ticks();
    let result = wait_fds(p,records[0..count*8],ticks);
    if result < 0 { return result; }
    for i in count { if (records[8*i+6] & 32) != 0 { return -9; } }
    var hits = 0;
    for k in 3 {
        if sets[k] == 0 || count == 0 { continue; }
        var value = 0 as u64;
        let flags = if k == 0 { 25 } else { if k == 1 { 12 } else { 2 } };
        for i in count {
            if (records[i*8+4] & want[k]) != 0 && (records[i*8+6] & flags) != 0 {
                value |= (1 as u64)<<i;
                hits += 1;
            }
        }
        put64(mask,0,value);
        if copy_out(buf,sets[k],mask) != 0 { return -14; }
    }
    if tv != 0 {
        let elapsed = nic_ticks()-start;
        let left = if elapsed < ticks { ticks-elapsed } else { 0 };
        put64(ts,0,left/100);
        put64(ts,8,(left%100)*10000);
        if copy_out(buf,tv,ts) != 0 { return -14; }
    }
    return hits;
}
