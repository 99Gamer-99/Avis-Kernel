import src.wire;

// AF_INET descriptors share their endpoint state across fork.
// Eight fixed slots just before the per-flow buffers. Offset 0 type,
// 1 reference count, 2 peer, 3 listening, 4 port, 6 sender, 8 unread,
// 10 queue head, 11 peer FIN, 12 peer port, 14 nonblock, 15 NODELAY,
// 16 queue tail, 17/18 local read/write shutdown, 19 bind scope
// (0 loopback, 1 virtio, 2 wildcard), 20 accepted, 21 pending SYNs,
// 32 payload. Endpoint ports are stored in wire order.
let NET = 17*STRIDE;
let ENDPOINTS = 8;
let SLOT = 576;
let PAYLOAD = 512;

fn is_socket(fd: u64) -> bool {
    if fd < 3 || fd >= FD_CAP { return false; }
    let h = handles[fd as i64];
    return h.node == 0 && h.pos >= NET && h.pos < NET+ENDPOINTS*SLOT;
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
    if p[at+3] != 0 {
        // A SYN awaiting its last ACK has no user descriptor yet.
        for i in flows.len {
            if flows[i].parent == at { detach(p,flows[i].wire_owner); }
        }
    }
    if select_wire(at) { wire_close(p[wire_slot()..wire_slot()+CHANNEL]); }
    let peer = p[at+2] as i64;
    if peer != 0 && p[at] == 1 {
        p[endpoint(peer)+2] = 0;
        p[endpoint(peer)+11] = 1;
    }
    let queued = p[at+10] as i64;
    let second = p[at+16] as i64;
    for j in SLOT { p[at+j] = 0; }
    if queued != 0 { detach(p,endpoint(queued)); }
    if second != 0 { detach(p,endpoint(second)); }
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
    let ip = get_ip(address,4);
    if ip != 0x7f000001 {
        if bind {
            if ip != SELF_IP && ip != 0 { return -99; }
            return elf16(address,2);
        }
        if ip < 0x01000000 || ip >= 0xe0000000 || ip>>24 == 127 || ip == SELF_IP { return -101; }
        if get_be(address,2) == 0 { return -22; }
        return (ip<<16) | get_be(address,2);
    }
    return elf16(address,2);
}

fn socket_name(buf: u8[:], port: i64, ip: i64, address: u64, length: u64) -> i64 {
    if !user_span(buf,length,4,true) { return -14; }
    var sa: u8[16] = [0;16];
    for j in 4 { sa[j] = buf[copy_source(buf,(length as i64)+j)]; }
    let cap = elf32(sa,0);
    if cap < 16 { return -22; }
    sa[0] = 2;
    sa[1] = 0;
    if ip == 0x7f000001 { short_store(sa,2,port); } else { set_be(sa,2,port); }
    set_ip(sa,4,ip);
    if copy_out(buf,address,sa) != 0 || !proc_word(buf,length,16) { return -14; }
    return 0;
}

fn locate(p: const u8[:], port: i64, kind: i64) -> i64 {
    for i in ENDPOINTS {
        let at = NET+i*SLOT;
        if p[at] == kind && p[at+20] == 0 && port != 0 && elf16(p,at+4) == port { return at; }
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

// Count both completed connections and reservations for passive opens.
// The first and second queue entries each own a reference until accept.
fn backlog_full(p: const u8[:], at: i64) -> bool {
    var used = p[at+21] as i64;
    if p[at+10] != 0 { used += 1; }
    if p[at+16] != 0 { used += 1; }
    return used >= p[at+3];
}

fn queue_child(p: u8[:], at: i64, child: i64) {
    p[child+20] = 1;
    p[child+15] = p[at+15];
    if p[at+10] == 0 { p[at+10] = socket_id(child); }
    else { p[at+16] = socket_id(child); }
}

fn peer_name(buf: u8[:], p: const u8[:], at: i64, name: u64, size: u64) -> i64 {
    if select_wire(at) {
        let flow = flows[selected];
        if flow.listening || flow.opening { return -107; }
        return socket_name(buf,flow.remote_port,flow.remote_ip,name,size);
    }
    let port = elf16(p,at+12);
    if port == 0 { return -107; }
    return socket_name(buf,port,0x7f000001,name,size);
}

fn take_connection(buf: u8[:], p: u8[:], at: i64, name: u64, size: u64, flags: u64) -> i64 {
    if (flags & ~0x80800) != 0 || p[at+3] == 0 { return -22; }
    if p[at+10] == 0 && select_wire(at) {
        let err = wire_wait(p,1,p[at+14] != 0);
        if err < 0 { return err; }
    }
    if p[at+10] == 0 { return -11; }
    let fd = net_fd();
    if fd < 0 { return fd; }
    let child = endpoint(p[at+10]);
    // A bad address must not consume the pending connection or an fd.
    if name != 0 {
        let err = peer_name(buf,p,child,name,size);
        if err != 0 { return err; }
    }
    p[at+10] = p[at+16];
    p[at+16] = 0;
    p[child+14] = if (flags & 2048) != 0 { 1 } else { 0 };
    handles[fd] = Handle { 0,child,(flags & 0x80000) != 0,0 };
    return fd;
}

fn local_payload(buf: const u8[:], p: u8[:], at: i64, to: i64, b: u64, c: u64) -> i64 {
    if !user_span(buf,b,c,false) { return -14; }
    for j in c as i64 { p[to+32+j] = buf[copy_source(buf,(b as i64)+j)]; }
    short_store(p,to+6,elf16(p,at+4));
    short_store(p,to+8,c as i64);
    return c as i64;
}

fn local_socket(buf: u8[:], p: u8[:], op: u64, a: u64, b: u64, c: u64, flags: u64, e: u64, f: u64) -> i64 {
    if op == 41 {
        if a != 2 { return -97; }
        let base = b & ~0x80800;
        if base == 3 { return -1; }
        if base != 1 && base != 2 { return -22; }
        if c != 0 && c != (if base == 1 { 6 } else { 17 }) { return -93; }
        let fd = net_fd();
        if fd < 0 { return fd; }
        let slot = net_alloc(p,base as i64);
        if slot < 0 { return slot; }
        handles[fd].pos = slot;
        handles[fd].cloexec = (b & 0x80000) != 0;
        p[slot+14] = if (b & 2048) != 0 { 1 } else { 0 };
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
    if op == 72 {
        if b == 1 { return if handles[a as i64].cloexec { 1 } else { 0 }; }
        if b == 2 && c <= 1 { handles[a as i64].cloexec = c == 1; return 0; }
        if b == 3 { return 2+2048*(p[at+14] as i64); }
        if b == 4 && (c & ~0x802) == 0 {
            if kind == 3 && (c & 2048) == 0 { return -22; }
            p[at+14] = if (c & 2048) != 0 { 1 } else { 0 };
            return 0;
        }
        return -22;
    }
    if kind == 3 { return event_io(buf,p,at,op,b,c); }
    if op == 54 || op == 55 { return socket_option(buf,p,at,op,b,c,flags,e); }
    let nonblock = p[at+14] != 0;
    if op == 43 || op == 288 {
        return take_connection(buf,p,at,b,c,if op == 288 { flags } else { 0 });
    }
    if op == 52 { return peer_name(buf,p,at,b,c); }
    if op == 48 {
        if b > 2 { return -22; }
        if kind != 1 || p[at+3] != 0 { return -107; }
        if select_wire(at) { return wire_shutdown(p,b); }
        if peer == 0 { return -107; }
        if b != 1 { p[at+17] = 1; }
        if b != 0 {
            p[at+18] = 1;
            let remote = endpoint(peer);
            p[remote+11] = 1;
        }
        return 0;
    }
    if op == 51 && (p[at+3] != 0 || !select_wire(at)) {
        if p[at+19] != 0 {
            return socket_name(buf,get_be(p,at+4),if p[at+19] == 1 { SELF_IP } else { 0 },b,c);
        }
        return socket_name(buf,local,0x7f000001,b,c);
    }
    if op == 50 {
        if kind != 1 || local == 0 || peer != 0 || p[at+11] != 0 || p[at+20] != 0 { return -22; }
        if p[at+19] != 0 && p[at+3] == 0 {
            let status = start_route(p,at,0,get_be(p,at+4),false);
            if status != 0 { return status; }
        }
        p[at+3] = if b > 1 { 2 } else { 1 };
        return 0;
    }
    if p[at+3] != 0 { return if op == 42 || op == 49 { -22 } else { -107 }; }
    if op == 44 && kind == 2 && e != 0 {
        if (flags & ~0x4140) != 0 { return -95; }
        let dest = socket_port(buf,e,f,false);
        if dest < 0 { return dest; }
        if select_wire(at) {
            if dest != ((flows[selected].remote_ip<<16) | flows[selected].remote_port) { return -106; }
        } else if dest > 65535 {
            if peer != 0 || local != 0 || elf16(p,at+12) != 0 { return -95; }
            let status = start_route(p,at,kind,dest,nonblock);
            if status != 0 { return status; }
        }
    }
    if select_wire(at) {
        let flow = flows[selected];
        if op == 51 { return socket_name(buf,flow.local_port,SELF_IP,b,c); }
        if op == 47 { return socket_message(buf,p,b,c,nonblock); }
        if op == 44 && ((flags & ~0x4040) != 0 || (kind == 1 && e != 0)) { return -95; }
        if op == 45 && (flags & ~0x42) != 0 { return -95; }
        if op == 45 && e != 0 {
            let err = socket_name(buf,flow.remote_port,flow.remote_ip,e,f);
            if err != 0 { return err; }
        }
        let use_flags = op == 44 || op == 45;
        return wire_io(buf,p,op,b,c,nonblock || (use_flags && (flags & 64) != 0),op == 45 && (flags & 2) != 0);
    }
    if op == 49 || op == 42 {
        let port = socket_port(buf,b,c,op == 49);
        if port < 0 { return port; }
        if op == 49 {
            if local != 0 { return -22; }
            let first = buf[copy_source(buf,(b as i64)+4)];
            if first != 127 && kind == 2 {
                if port == 0 && first == 0 { return 0; }
                return -99;
            }
            if locate(p,port,kind) >= 0 { return -98; }
            if first != 127 {
                // High byte of the network-order port is first in memory.
                if port != 0 && (port & 255) < 4 { return -13; }
                p[at+19] = if first == 0 { 2 } else { 1 };
            }
            if port == 0 { return auto_port(p,at); }
            short_store(p,at+4,port);
            return 0;
        }
        if peer != 0 || p[at+11] != 0 { return -106; }
        if port > 65535 {
            if local != 0 || elf16(p,at+12) != 0 { return -95; }
            return start_route(p,at,kind,port,nonblock);
        }
        let target = locate(p,port,kind);
        if target < 0 { return target; }
        if auto_port(p,at) != 0 { return -98; }
        if kind == 2 {
            short_store(p,at+12,port);
            return 0;
        }
        if p[target+19] == 1 { return -111; }
        // A vacant listener has room without a second queue lookup.
        if p[target+3] == 0 || p[target+10] != 0 || p[target+21] != 0 {
            if backlog_full(p,target) { return -111; }
        }
        let child = net_alloc(p,1);
        if child < 0 { return child; }
        p[at+2] = socket_id(child);
        p[child+2] = socket_id(at);
        short_store(p,at+12,port);
        short_store(p,child+4,port);
        short_store(p,child+12,elf16(p,at+4));
        queue_child(p,target,child);
        return 0;
    }
    if op != 0 && op != 1 && op != 44 && op != 45 { return -95; }
    if (op == 44 && (flags & ~0x4040) != 0) || (op == 45 && (flags & ~0x142) != 0) { return -22; }
    if c == 0 { return 0; }
    if op == 1 || op == 44 {
        if p[at+18] != 0 { return -32; }
        var to = endpoint(peer);
        if kind == 2 {
            if c > PAYLOAD { return -90; }
            let port = if op == 44 && e != 0 { socket_port(buf,e,f,false) } else { elf16(p,at+12) };
            if port < 0 { return port; }
            to = locate(p,port,2);
            if to < 0 { return -111; }
            if auto_port(p,at) != 0 { return -98; }
        } else if peer == 0 { return if p[at+11] == 1 { -32 } else { -107 }; }
        if p[to+17] != 0 { return -32; }
        if elf16(p,to+8) != 0 { return -11; }
        // Datagram sends are atomic. TCP can report a short write and
        // let the sender resume at the first unsent byte after a read.
        let size = if c > PAYLOAD { PAYLOAD as u64 } else { c };
        return local_payload(buf,p,at,to,b,size);
    }
    let count = elf16(p,at+8);
    if count == 0 {
        if p[at+11] != 0 || p[at+17] != 0 { return 0; }
        if kind == 1 && peer == 0 { return -107; }
        return -11;
    }
    let n = if c < count as u64 { c as i64 } else { count };
    if !user_span(buf,b,n as u64,true) { return -14; }
    if op == 45 && e != 0 {
        let err = socket_name(buf,elf16(p,at+6),0x7f000001,e,f);
        if err != 0 { return err; }
    }
    if copy_out(buf,b,p[at+32..at+32+n]) != 0 { return -14; }
    if op == 45 && (flags & 2) != 0 { return n; }
    let left = if kind == 1 { count-n } else { 0 };
    for j in count { p[at+32+j] = if j < left { p[at+32+n+j] } else { 0 }; }
    short_store(p,at+8,left);
    return n;
}

fn start_route(p: u8[:], at: i64, kind: i64, dest: i64, nonblock: bool) -> i64 {
    let status = wire_open(p,at,kind,dest>>16,dest & 65535,nonblock);
    if status < 0 && status != -115 && select_wire(at) {
        wire_close(p[wire_slot()..wire_slot()+CHANNEL]);
    }
    return status;
}

fn net_copy(buf: const u8[:], ptr: u64, data: u8[:]) -> bool {
    if !user_span(buf,ptr,data.len as u64,false) { return false; }
    for i in data.len { data[i] = buf[copy_source(buf,(ptr as i64)+i)]; }
    return true;
}

fn socket_option(buf: u8[:], p: u8[:], at: i64, op: u64, level: u64, option: u64, ptr: u64, size: u64) -> i64 {
    var word: u8[4] = [0;4];
    // This sender always flushes a segment immediately, without Nagle.
    let nodelay = level == 6 && option == 1 && p[at] == 1;
    if op == 54 {
        if !nodelay { return -92; }
        if size < 4 { return -22; }
        if !net_copy(buf,ptr,word) { return -14; }
        p[at+15] = if elf32(word,0) != 0 { 1 } else { 0 };
        return 0;
    }
    if !net_copy(buf,size,word) || !user_span(buf,size,4,true) { return -14; }
    if elf32(word,0) < 4 { return -22; }
    var value = 0;
    var clear = false;
    if nodelay { value = p[at+15]; }
    else if level == 1 && option == 3 { value = p[at]; }
    else if level == 1 && option == 30 { value = if p[at+3] != 0 { 1 } else { 0 }; }
    else if level == 1 && option == 4 {
        if select_wire(at) {
            let events = wire_events(p);
            if (events & 8) != 0 && !flows[selected].reported && flows[selected].failure != 0 {
                value = -flows[selected].failure;
                clear = true;
            }
        }
    } else { return -92; }
    if !proc_word(buf,ptr,value) || ptr == 0 || !proc_word(buf,size,4) { return -14; }
    if clear { flows[selected].reported = true; }
    return 0;
}

// Linux x86-64 recvmsg with one iovec, as used by the musl DNS resolver.
fn socket_message(buf: u8[:], p: u8[:], msg: u64, flags: u64, nonblock: bool) -> i64 {
    var hdr: u8[56] = [0;56];
    var vec: u8[16] = [0;16];
    if !net_copy(buf,msg,hdr) || !user_span(buf,msg,56,true) { return -14; }
    if elf64(hdr,24) != 1 || (flags & ~0x42) != 0 { return -95; }
    if !net_copy(buf,elf64(hdr,16),vec) { return -14; }
    let name = elf64(hdr,0);
    if name != 0 {
        let err = socket_name(buf,flows[selected].remote_port,flows[selected].remote_ip,name,msg+8);
        if err != 0 { return err; }
    }
    let len = elf64(vec,8);
    let status = wire_wait(p,1,nonblock || (flags & 64) != 0);
    if status != 0 { return status; }
    let trunc = flows[selected].protocol == UDP && len < flows[selected].unread as u64;
    let result = wire_io(buf,p,45,elf64(vec,0),len,true,(flags & 2) != 0);
    if result < 0 { return result; }
    var tail: u8[12] = [0;12];
    if trunc { tail[8] = 32; }
    if copy_out(buf,msg+40,tail) != 0 { return -14; }
    return result;
}

// Nonblocking eventfd2 for single-threaded event loops. The counter uses
// the same last-close and fork reference counting as socket endpoints.
fn event_open(p: u8[:], initial: u64, flags: u64) -> i64 {
    if (flags & ~0x80800) != 0 || (flags & 2048) == 0 { return -22; }
    let fd = net_fd();
    if fd < 0 { return fd; }
    let at = net_alloc(p,3);
    if at < 0 { return at; }
    handles[fd].pos = at;
    handles[fd].cloexec = (flags & 0x80000) != 0;
    p[at+14] = 1;
    put64(p,at+32,initial & 0xffffffff);
    return fd;
}

fn event_io(buf: u8[:], p: u8[:], at: i64, op: u64, ptr: u64, len: u64) -> i64 {
    if op != 0 && op != 1 { return -88; }
    if len < 8 { return -22; }
    let old = elf64(p,at+32);
    if op == 0 {
        if old == 0 { return -11; }
        if copy_out(buf,ptr,p[at+32..at+40]) != 0 { return -14; }
        put64(p,at+32,0);
    } else {
        var value: u8[8] = [0;8];
        if !net_copy(buf,ptr,value) { return -14; }
        let add = elf64(value,0);
        if add == ~0 { return -22; }
        if add >= ~old { return -11; }
        put64(p,at+32,old+add);
    }
    return 8;
}
