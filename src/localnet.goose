import src.wire;

// AF_INET local endpoints. Only an explicit net boot registers a route.
// Eight fixed slots in the final supervisor page group. Offset 0 type,
// 1 reference count, 2 peer, 3 listening, 4 port, 6 sender, 8 unread,
// 10 pending accept, 11 peer closed, 32 payload. Ports stored in wire order.
let NET = 17*STRIDE;
let ENDPOINTS = 8;
let SLOT = 576;
let PAYLOAD = 512;

fn is_socket(fd: u64) -> bool {
    if fd < 3 || fd >= FD_CAP { return false; }
    let h = handles[fd as i64];
    return h.node == 0 && h.pos >= NET && h.pos < NET+STRIDE;
}

fn net_clone(p: u8[:]) {
    for i in FD_CAP {
        if is_socket(i as u64) { p[handles[i].pos+1] += 1; }
    }
}

fn net_release(p: u8[:]) {
    for i in FD_CAP {
        if is_socket(i as u64) { detach(p,handles[i].pos); }
    }
}

fn endpoint(id: i64) -> i64 { return NET+(id-1)*SLOT; }
fn socket_id(at: i64) -> u8 { return ((at-NET)/SLOT+1) as u8; }

recursive fn detach(p: u8[:], at: i64) {
    p[at+1] -= 1;
    if p[at+1] != 0 { return; }
    if select_wire(at) { wire_close(p[wire_slot()..wire_slot()+CHANNEL]); }
    let peer = p[at+2] as i64;
    if peer != 0 && p[at] == 1 {
        p[endpoint(peer)+2] = 0;
        p[endpoint(peer)+11] = 1;
    }
    let queued = p[at+10] as i64;
    for j in SLOT { p[at+j] = 0; }
    if queued != 0 { detach(p,endpoint(queued)); }
}

fn net_fd() -> i64 {
    for i in FD_CAP {
        if i >= 3 && i < fd_ceiling && handles[i].node == 0 && handles[i].pos == 0 { return i; }
    }
    return -24;
}

fn net_alloc(p: u8[:], kind: i64) -> i64 {
    for i in ENDPOINTS {
        let at = NET+i*SLOT;
        if p[at] == 0 {
            p[at] = kind as u8;
            p[at+1] = 1;
            return at;
        }
    }
    return -105;
}

fn socket_port(buf: const u8[:], ptr: u64, size: u64, bind: bool) -> i64 {
    if size < 16 { return -22; }
    if !user_span(buf,ptr,16,false) { return -14; }
    var address: u8[8] = [0;8];
    for j in 8 { address[j] = buf[copy_source(buf,(ptr as i64)+j)]; }
    if elf16(address,0) != 2 { return -97; }
    if !bind && net_port != 0 && elf32(address,4) == 0x0202000a && get_be(address,2) == net_port { return 65536; }
    if elf32(address,4) != 0x0100007f { return if bind { -99 } else { -101 }; }
    return elf16(address,2);
}

fn socket_name(buf: u8[:], port: i64, address: u64, length: u64) -> i64 {
    if !user_span(buf,length,4,true) { return -14; }
    var sa: u8[16] = [0;16];
    for j in 4 { sa[j] = buf[copy_source(buf,(length as i64)+j)]; }
    let cap = elf32(sa,0);
    if cap < 16 { return -22; }
    put64(sa,0,0x0100007f00000002 | ((port as u64)<<16));
    if copy_out(buf,address,sa) != 0 || !proc_word(buf,length,16) { return -14; }
    return 0;
}

fn locate(p: const u8[:], port: i64, kind: i64) -> i64 {
    for i in ENDPOINTS {
        let at = NET+i*SLOT;
        if p[at] == kind && port != 0 && elf16(p,at+4) == port { return at; }
    }
    return -111;
}

fn auto_port(p: u8[:], at: i64) -> i64 {
    if elf16(p,at+4) != 0 { return 0; }
    for j in ENDPOINTS {
        let port = 192+j*256;
        if locate(p,port,p[at]) < 0 { short_store(p,at+4,port); return 0; }
    }
    return -98;
}

fn local_socket(buf: u8[:], p: u8[:], op: u64, a: u64, b: u64, c: u64, flags: u64, e: u64, f: u64) -> i64 {
    if op == 41 {
        if a != 2 { return -97; }
        if b == 3 { return -1; }
        if b != 1 && b != 2 { return -22; }
        if c != 0 && c != (if b == 1 { 6 } else { 17 }) { return -93; }
        let fd = net_fd();
        if fd < 0 { return fd; }
        let slot = net_alloc(p,b as i64);
        if slot < 0 { return slot; }
        handles[fd].pos = slot;
        return fd;
    }
    if !is_socket(a) { return if a < 3 || (a < FD_CAP && handles[a as i64].node != 0) { -88 } else { -9 }; }
    let at = handles[a as i64].pos;
    let kind = p[at] as i64;
    let local = elf16(p,at+4);
    let peer = p[at+2] as i64;
    if op == 3 {
        detach(p,at);
        handles[a as i64] = Handle { .. };
        return 0;
    }
    if select_wire(at) {
        if flags != 0 && (op == 44 || op == 45) { return -95; }
        if (op == 44 || op == 45) && e != 0 { return -95; }
        return wire_io(buf,p,op,b,c);
    }
    if op == 51 { return socket_name(buf,local,b,c); }
    if op == 50 {
        if kind != 1 || local == 0 || peer != 0 { return -22; }
        p[at+3] = 1;
        return 0;
    }
    if op == 49 || op == 42 {
        let port = socket_port(buf,b,c,op == 49);
        if port < 0 { return port; }
        if op == 49 {
            if local != 0 { return -22; }
            if port == 0 { return auto_port(p,at); }
            if locate(p,port,kind) >= 0 { return -98; }
            short_store(p,at+4,port);
            return 0;
        }
        if peer != 0 { return -106; }
        if port == 65536 {
            if local != 0 || family { return -95; }
            let status = wire_open(p,at,kind);
            if status < 0 && select_wire(at) { wire_close(p[wire_slot()..wire_slot()+CHANNEL]); }
            return status;
        }
        let target = locate(p,port,kind);
        if target < 0 { return target; }
        if auto_port(p,at) != 0 { return -98; }
        if kind == 2 {
            short_store(p,at+12,port);
            return 0;
        }
        if p[target+3] == 0 || p[target+10] != 0 { return -111; }
        let child = net_alloc(p,1);
        if child < 0 { return child; }
        p[at+2] = socket_id(child);
        p[child+2] = socket_id(at);
        p[target+10] = socket_id(child);
        return 0;
    }
    if op == 43 {
        if p[at+3] == 0 || b != 0 { return -22; }
        if p[at+10] == 0 { return -11; }
        let fd = net_fd();
        if fd < 0 { return fd; }
        handles[fd].pos = endpoint(p[at+10]);
        p[at+10] = 0;
        return fd;
    }
    if op != 0 && op != 1 && op != 44 && op != 45 { return -95; }
    if (op == 44 || op == 45) && (flags & ~256) != 0 { return -22; }
    if c == 0 { return 0; }
    if op == 1 || op == 44 {
        if c > PAYLOAD { return -90; }
        var to = endpoint(peer);
        if kind == 2 {
            let port = if op == 44 && e != 0 { socket_port(buf,e,f,false) } else { elf16(p,at+12) };
            if port < 0 { return port; }
            to = locate(p,port,2);
            if to < 0 { return -111; }
            if auto_port(p,at) != 0 { return -98; }
        } else if peer == 0 { return if p[at+11] == 1 { -32 } else { -107 }; }
        if elf16(p,to+8) != 0 { return -11; }
        if !user_span(buf,b,c,false) { return -14; }
        for j in c as i64 { p[to+32+j] = buf[copy_source(buf,(b as i64)+j)]; }
        short_store(p,to+6,elf16(p,at+4));
        short_store(p,to+8,c as i64);
        return c as i64;
    }
    let count = elf16(p,at+8);
    if count == 0 {
        if kind == 1 && peer == 0 { return if p[at+11] != 0 { 0 } else { -107 }; }
        return -11;
    }
    let n = if c < count as u64 { c as i64 } else { count };
    if !user_span(buf,b,n as u64,true) { return -14; }
    if op == 45 && e != 0 {
        let err = socket_name(buf,elf16(p,at+6),e,f);
        if err != 0 { return err; }
    }
    if copy_out(buf,b,p[at+32..at+32+n]) != 0 { return -14; }
    let left = if kind == 1 { count-n } else { 0 };
    for j in count { p[at+32+j] = if j < left { p[at+32+n+j] } else { 0 }; }
    short_store(p,at+8,left);
    return n;
}
