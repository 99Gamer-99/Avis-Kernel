import src.process;

// QEMU user networking resolves only the gateway at layer 2. The IP
// destination, ports, sequence space and buffered frames belong to each flow.
extern fn nic_start() -> i64;
extern fn nic_send(data: const u8&, len: i64) -> i64;
extern fn nic_recv(data: u8&) -> i64;
let SELF_IP = 0x0a00020f;
let HOST_IP = 0x0a000202;
let MAC_AT = 3072;
let PACKET = 1514;
let TCP = 6;
let UDP = 17;
extern fn nic_ticks() -> u64;
// The endpoint table occupies 4608 bytes following the exec staging area.
// Three private channels end before the disk bank. No DMA to these pages.
let WIRE_AT = 17*STRIDE+8192;
let CHANNEL = 21504;
let DATA_AT = 4096+10*1536;
let QUEUE = 10;
struct Flow {
    remote_ip: i64 = 0,
    remote_port: i64 = 0,
    opening: bool = false,
    listening: bool = false,
    // Nonzero only between a passive SYN and the final ACK.
    parent: i64 = 0,
    read_closed: bool = false,
    write_closed: bool = false,
    fin_sent: bool = false,
    fin_pending: bool = false,
    failure: i64 = 0,
    reported: bool = false,
    retry_at: u64 = 0,
    attempts: i64 = 0,
    pending_tx: i64 = 0,
    peer_window: i64 = 0,
    wire_owner: i64 = 0,
    local_port: i64 = 0,
    protocol: i64 = 0,
    snd: i64 = 0,
    rcv: i64 = 0,
    unread: i64 = 0,
    empty_datagram: bool = false,
    pos_rx: i64 = 0,
    eof_rx: bool = false,
    head: i64 = 0,
    queued: i64 = 0
}
var flows: Flow[3];
var selected: i64;
var port_seed: i64;

fn select_wire(at: i64) -> bool {
    for i in flows.len {
        if flows[i].wire_owner == at { selected = i; return true; }
    }
    return false;
}

fn wire_slot() -> i64 { return WIRE_AT+selected*CHANNEL; }

// Save complete validated frames for the peer, including its ACK and FIN.
// Queue overflow leaves TCP data unacknowledged for retransmission.
fn next_frame(wire_buffer: u8[:], mem: u8[:]) -> i64 {
    if flows[selected].queued > 0 {
        let at = 4096+1536*flows[selected].head;
        let n = elf16(mem,at);
        for j in n { mem[j] = mem[at+2+j]; }
        flows[selected].head = (flows[selected].head+1)%QUEUE;
        flows[selected].queued -= 1;
        return n;
    }
    let n = nic_recv(mem[0]);
    if n < 42 { return n; }
    // A complete peer tuple takes precedence over the listening port.
    var listener = -1;
    for peer in flows.len {
        if peer == selected || flows[peer].wire_owner == 0 { continue; }
        let dest = flows[peer];
        if dest.listening {
            if dest.local_port == get_be(mem,36) { listener = peer; }
            continue;
        }
        if packet_body(mem,n,dest.protocol,dest.local_port,dest.remote_port,dest.remote_ip) >= 0 {
            park_frame(wire_buffer,peer,mem,n);
            return 0;
        }
    }
    if listener >= 0 && n >= 54 && (mem[47] & 23) == 2 &&
       packet_body(mem,n,TCP,get_be(mem,36),get_be(mem,34),get_ip(mem,26)) >= 0 {
        park_frame(wire_buffer,listener,mem,n);
        return 0;
    }
    return n;
}

fn park_frame(wire_buffer: u8[:], peer: i64, mem: const u8[:], n: i64) {
    let dest = flows[peer];
    if dest.queued < QUEUE {
        let at = WIRE_AT+peer*CHANNEL+4096+1536*((dest.head+dest.queued)%QUEUE);
        short_store(wire_buffer,at,n);
        for j in n { wire_buffer[at+2+j] = mem[j]; }
        flows[peer].queued += 1;
    }
}
var packet_id: i64;

fn get_be(x: const u8[:], i: i64) -> i64 {
    return ((x[i] as i64)<<8) | x[i+1];
}

fn get_ip(x: const u8[:], i: i64) -> i64 {
    return (get_be(x,i)<<16) | get_be(x,i+2);
}

fn set_be(x: u8[:], i: i64, n: i64) {
    x[i] = ((n>>8) & 255) as u8;
    x[i+1] = (n & 255) as u8;
}

fn set_ip(x: u8[:], i: i64, n: i64) {
    set_be(x,i,n>>16);
    set_be(x,i+2,n);
}

// Fold each carry back into the lower 16 bits. A valid incoming sum
// including the checksum field produces zero.
fn net_sum(x: const u8[:], begin: i64, len: i64, initial: i64) -> i64 {
    var sum = initial;
    for i in len/2 { sum += get_be(x,begin+2*i); }
    if len%2 == 1 { sum += (x[begin+len-1] as i64)<<8; }
    while sum > 65535 { sum = (sum & 65535)+(sum>>16); }
    return 65535-sum;
}

fn pseudo(proto: i64, length: i64, ip: i64) -> i64 {
    return (SELF_IP>>16)+(SELF_IP & 65535)+(ip>>16)+(ip & 65535)+proto+length;
}

fn station(x: u8[:], start: i64) {
    set_ip(x,start,0x52540012);
    set_be(x,start+4,0x3456);
}

fn ether(mem: u8[:], tx: u8[:], tag: i64, broadcast: bool) {
    for i in 6 { tx[i] = mem[MAC_AT+i]; if broadcast { tx[i] = 255; } }
    station(tx,6);
    set_be(tx,12,tag);
}

fn arp_send(mem: u8[:], request: bool) -> i64 {
    let tx = mem[1536..1536+PACKET];
    for i in 60 { tx[i] = 0; }
    ether(mem,tx,0x806,request);
    set_ip(tx,14,0x00010800);
    set_be(tx,18,0x0604);
    set_be(tx,20,if request { 1 } else { 2 });
    station(tx,22);
    set_ip(tx,28,SELF_IP);
    if !request { for j in 6 { tx[32+j] = tx[j]; } }
    set_ip(tx,38,HOST_IP);
    return nic_send(tx[0],60);
}

fn arp_receive(mem: u8[:], length: i64) -> bool {
    if length < 42 || get_be(mem,12) != 0x806 || get_ip(mem,14) != 0x00010800 ||
       get_be(mem,18) != 0x0604 || get_ip(mem,28) != HOST_IP || get_ip(mem,38) != SELF_IP ||
       (mem[6] & 1) != 0 { return false; }
    let op = get_be(mem,20);
    if op != 1 && op != 2 { return false; }
    if op == 2 && (get_ip(mem,32) != 0x52540012 || get_be(mem,36) != 0x3456) { return false; }
    for i in 6 { if mem[6+i] != mem[22+i] { return false; } }
    for i in 6 { mem[MAC_AT+i] = mem[6+i]; }
    if op == 1 && arp_send(mem,false) != 0 { return false; }
    return true;
}

// Payload has already been copied into the private TX slot.
fn transmit(mem: u8[:], flags: i64, bytes: i64) -> i64 {
    let tx = mem[1536..1536+PACKET];
    let hlen = if flows[selected].protocol == UDP { 8 } else { if (flags & 2) != 0 { 24 } else { 20 } };
    let size = hlen+bytes;
    for i in 34+hlen { tx[i] = 0; }
    ether(mem,tx,0x800,false);
    tx[14] = 0x45;
    set_be(tx,16,20+size);
    packet_id = (packet_id+1) & 65535;
    set_be(tx,18,packet_id);
    set_be(tx,20,0x4000);
    tx[22] = 64;
    tx[23] = flows[selected].protocol as u8;
    set_ip(tx,26,SELF_IP);
    let ip = flows[selected].remote_ip;
    set_ip(tx,30,ip);
    set_be(tx,24,net_sum(tx,14,20,0));
    set_be(tx,34,flows[selected].local_port);
    set_be(tx,36,flows[selected].remote_port);
    if flows[selected].protocol == UDP {
        set_be(tx,38,size);
        let sum = net_sum(tx,34,size,pseudo(UDP,size,ip));
        set_be(tx,40,if sum == 0 { 65535 } else { sum });
    } else {
        set_ip(tx,38,flows[selected].snd);
        set_ip(tx,42,flows[selected].rcv);
        tx[46] = (hlen*4) as u8;
        tx[47] = flags as u8;
        set_be(tx,48,5840);
        if (flags & 2) != 0 { set_ip(tx,54,0x020405b4); }
        set_be(tx,50,net_sum(tx,34,size,pseudo(TCP,size,ip)));
    }
    return nic_send(tx[0],34+size);
}

// Returns the payload offset. Accept no fragments, IP options or offloaded
// checksums. All lengths come from this frame, never from a previous packet.
fn packet_body(rx: const u8[:], n: i64, proto: i64, local: i64, remote: i64, ip: i64) -> i64 {
    if n < 34 || n > PACKET || get_ip(rx,0) != 0x52540012 || get_be(rx,4) != 0x3456 ||
       get_be(rx,12) != 0x800 || rx[14] != 0x45 || rx[23] != proto ||
       get_ip(rx,26) != ip || get_ip(rx,30) != SELF_IP { return -1; }
    let size = get_be(rx,16)-20;
    if size < 8 || size+34 > n || (get_be(rx,20) & 0xbfff) != 0 ||
       net_sum(rx,14,20,0) != 0 { return -2; }
    if get_be(rx,34) != remote || get_be(rx,36) != local { return -3; }
    if proto == UDP {
        if get_be(rx,38) != size { return -4; }
        if get_be(rx,40) != 0 && net_sum(rx,34,size,pseudo(UDP,size,ip)) != 0 { return -5; }
        return 42;
    }
    if proto != TCP || size < 20 { return -6; }
    let h = ((rx[46] as i64)>>4)*4;
    if h < 20 || h > size { return -7; }
    if net_sum(rx,34,size,pseudo(TCP,size,ip)) != 0 { return -8; }
    return 34+h;
}

fn serial_ok(flags: i64, seq: i64, want: i64) -> bool {
    return (flags & 2) == 0 && seq == want;
}

// A listener uses one channel for ARP and new SYNs. Established children
// keep their own channel and outlive the listener after accept. No endpoint
// or slot is reserved for malformed frames, a full queue or a duplicate SYN.
fn receive_syn(p: u8[:], mem: u8[:], n: i64) -> i64 {
    let owner = selected;
    let server = flows[owner];
    let at = server.wire_owner;
    if n < 54 || (mem[47] & 63) != 2 || backlog_full(p,at) { return 1; }
    let remote = get_be(mem,34);
    let ip = get_ip(mem,26);
    if ip < 0x01000000 || ip >= 0xe0000000 || ip == SELF_IP || ip>>24 == 127 || remote == 0 { return 1; }
    let start = packet_body(mem,n,TCP,server.local_port,remote,ip);
    if start < 0 || start != 14+get_be(mem,16) { return 1; }
    var free = -1;
    for i in flows.len {
        let dest = flows[i];
        if dest.wire_owner == 0 { free = i; }
        else if dest.local_port == server.local_port && dest.remote_ip == ip &&
                dest.remote_port == remote && dest.protocol == TCP { return 1; }
    }
    if free < 0 { return 1; }
    var seeds: u64[2] = [0;2];
    if !random_pair(seeds) { return -5; }
    let seq = (seeds[1] & 0xffffffff) as i64;
    clear_pair(seeds[0]);
    let child = net_alloc(p,1);
    if child < 0 { return 1; }
    p[at+21] += 1;
    selected = free;
    flows[free].wire_owner = child;
    flows[free].protocol = TCP;
    flows[free].parent = at;
    flows[free].opening = true;
    flows[free].local_port = server.local_port;
    flows[free].remote_ip = ip;
    flows[free].remote_port = remote;
    flows[free].rcv = (get_ip(mem,38)+1) & 0xffffffff;
    flows[free].snd = seq;
    let bank = p[wire_slot()..wire_slot()+CHANNEL];
    for j in 6 { bank[MAC_AT+j] = mem[MAC_AT+j]; }
    let sent = transmit(bank,18,0);
    flows[free].failure = sent;
    flows[free].retry_at = nic_ticks()+50;
    flows[free].snd = (seq+1) & 0xffffffff;
    selected = owner;
    return 1;
}

fn send_fin(mem: u8[:]) -> i64 {
    let rc = transmit(mem,17,0);
    if rc != 0 { return rc; }
    flows[selected].snd = (flows[selected].snd+1) & 0xffffffff;
    flows[selected].fin_sent = true;
    flows[selected].fin_pending = true;
    flows[selected].attempts = 0;
    flows[selected].retry_at = nic_ticks()+50;
    return 0;
}

fn wire_shutdown(p: u8[:], how: u64) -> i64 {
    // Consume an ACK already in the ring before deciding to defer FIN.
    if flows[selected].pending_tx != 0 { wire_pump(p); }
    let flow = flows[selected];
    if flow.opening || flow.failure != 0 { return -107; }
    if how != 0 && !flow.write_closed {
        if flow.pending_tx == 0 {
            let rc = send_fin(p[wire_slot()..wire_slot()+CHANNEL]);
            if rc != 0 { return rc; }
        }
        flows[selected].write_closed = true;
    }
    if how != 1 { flows[selected].read_closed = true; }
    return 0;
}

// Poll and blocking I/O use the same state machine. Neither switching
// descriptors nor processing an ACK may overwrite an unread payload.
fn wire_step(p: u8[:], mem: u8[:]) -> i64 {
    let n = next_frame(p,mem);
    if n <= 0 { return n; }
    if arp_receive(mem,n) { return 1; }
    if flows[selected].listening { return receive_syn(p,mem,n); }
    let flow = flows[selected];
    let start = packet_body(mem,n,flow.protocol,flow.local_port,flow.remote_port,flow.remote_ip);
    if start < 0 { return 1; }
    let count = 14+get_be(mem,16)-start;
    if flow.protocol == TCP {
        let flags = mem[47] as i64;
        let seq = get_ip(mem,38);
        if (flags & 4) != 0 {
            if flow.opening && flow.parent == 0 {
                if (flags & 16) != 0 && get_ip(mem,42) == flow.snd { return -111; }
            } else if seq == flow.rcv { return -104; }
            return 1;
        }
        if (flags & 16) == 0 { return 1; }
        // Full duplex: data may have crossed the segment or FIN still in
        // flight. Accept only an ACK inside [SND.UNA,SND.NXT] modulo 2^32.
        // Only a cumulative ACK through SND.NXT retires the retry buffer.
        let unacked = (flow.snd+0x100000000-get_ip(mem,42)) & 0xffffffff;
        let outstanding = if flow.fin_pending { 1 } else { flow.pending_tx };
        if unacked > outstanding { return 1; }
        if flow.opening && flow.parent == 0 {
            if (flags & 3) != 2 || count != 0 { return 1; }
            flows[selected].peer_window = get_be(mem,48);
            flows[selected].rcv = (seq+1) & 0xffffffff;
            flows[selected].opening = false;
            return transmit(mem,16,0);
        }
        if flow.opening {
            if !serial_ok(flags,seq,flow.rcv) { return 1; }
            p[flow.parent+21] -= 1;
            queue_child(p,flow.parent,flow.wire_owner);
            flows[selected].parent = 0;
            flows[selected].opening = false;
        }
        if !serial_ok(flags,seq,flow.rcv) {
            if transmit(mem,16,0) != 0 { return -5; }
            return 1;
        }
        if unacked == 0 {
            flows[selected].pending_tx = 0;
            flows[selected].fin_pending = false;
            flows[selected].peer_window = get_be(mem,48);
        }
        if count == 0 && (flags & 1) == 0 { return 1; }
        if flow.unread != 0 || flow.eof_rx { return transmit(mem,16,0); }
        flows[selected].eof_rx = (flags & 1) != 0;
        flows[selected].rcv = (flow.rcv+count+(flags & 1)) & 0xffffffff;
        if transmit(mem,16,0) != 0 { return -5; }
        if flow.read_closed { return 1; }
    }
    flows[selected].empty_datagram = flow.protocol == UDP && count == 0;
    flows[selected].unread = count;
    flows[selected].pos_rx = DATA_AT;
    for j in count { mem[DATA_AT+j] = mem[start+j]; }
    return 1;
}

fn wire_retry(mem: u8[:]) -> i64 {
    let flow = flows[selected];
    if flow.write_closed && flow.pending_tx == 0 && !flow.fin_sent { return send_fin(mem); }
    if (!flow.opening && !flow.fin_pending && flow.pending_tx == 0) || nic_ticks() < flow.retry_at { return 0; }
    if flow.attempts >= 3 { return -110; }
    let len = flow.pending_tx;
    for j in len { mem[1536+54+j] = mem[3104+j]; }
    let back = if flow.opening || flow.fin_pending { 1 } else { len };
    flows[selected].snd = (flow.snd+0x100000000-back) & 0xffffffff;
    let syn = if flow.parent != 0 { 18 } else { 2 };
    let status = transmit(mem,if flow.opening { syn } else { if flow.fin_pending { 17 } else { 24 } },len);
    flows[selected].snd = flow.snd;
    flows[selected].attempts += 1;
    // For an outgoing connection the host may still be waiting for the
    // remote handshake. Retry at 1, 3 and 7 s before the 15 s deadline.
    // Keep the short timeout for passive slots, data and FIN.
    let active = console_boot && flow.opening && flow.parent == 0;
    let delay = if active { (100 as u64) << (flow.attempts+1) } else { 50 as u64 };
    flows[selected].retry_at = nic_ticks()+delay;
    return status;
}

fn readable(flow: Flow) -> bool {
    return flow.unread != 0 || flow.empty_datagram || flow.eof_rx || flow.read_closed;
}

fn wire_pump(p: u8[:]) {
    let mem = p[wire_slot()..wire_slot()+CHANNEL];
    for round in 16 {
        if flows[selected].failure != 0 { break; }
        if readable(flows[selected]) && flows[selected].pending_tx == 0 && !flows[selected].fin_pending { break; }
        let status = wire_step(p,mem);
        if status < 0 { flows[selected].failure = status; }
        if status <= 0 { break; }
    }
    if flows[selected].failure == 0 {
        let retry = wire_retry(mem);
        if retry < 0 { flows[selected].failure = retry; }
    }
}

// Advance pending handshakes even when the caller polls only the server.
// Restore selected after servicing another slot, including on reset/timeout.
fn wire_events(p: u8[:]) -> i64 {
    let owner = selected;
    wire_pump(p);
    let flow = flows[owner];
    if flow.failure != 0 { return 28; }
    if flow.listening {
        let at = flow.wire_owner;
        for i in flows.len {
            if flows[i].parent != at { continue; }
            selected = i;
            wire_pump(p);
            if flows[i].failure != 0 && flows[i].parent == at {
                p[at+21] -= 1;
                detach(p,flows[i].wire_owner);
            }
            selected = owner;
        }
        return if p[at+10] != 0 { 1 } else { 0 };
    }
    if flow.opening { return 0; }
    var result = if flow.protocol == UDP || (flow.pending_tx == 0 && flow.peer_window > 0) { 4 } else { 0 };
    if readable(flow) { result |= 1; }
    if flow.write_closed { result &= ~4; }
    if flow.eof_rx || flow.read_closed {
        result |= 8192;
        if flow.write_closed { result |= 16; }
    }
    return result;
}

// Use PIT sleeps for real peers. These waits share the family's sleep
// budget, separate from charged CPU ticks. Diagnostic guests use icount.
fn wire_pause() -> bool {
    if sleep_charge >= (if console_boot { 6000 } else { 100 }) { return false; }
    sleep_charge += 1;
    pit_idle_until(nic_ticks()+1);
    return true;
}

fn wire_wait(p: u8[:], want: i64, immediate: bool) -> i64 {
    let active = flows[selected].opening && flows[selected].parent == 0;
    let timeout = if active { 1500 as u64 } else { 500 as u64 };
    let end = nic_ticks()+(if console_boot { timeout } else { 5 as u64 });
    for spin in 2000000 {
        let events = wire_events(p);
        if flows[selected].failure != 0 { return flows[selected].failure; }
        if (events & want) != 0 { return 0; }
        if immediate { return -11; }
        if nic_ticks() >= end { break; }
        if console_boot && (spin & 31) == 31 && !wire_pause() { break; }
    }
    return -110;
}

fn wire_close(mem: u8[:]) {
    let flow = flows[selected];
    if flow.protocol == TCP && !flow.listening && !flow.opening && !flow.fin_sent && flow.failure == 0 {
        if transmit(mem,17,0) == 0 { flows[selected].snd = (flow.snd+1) & 0xffffffff; }
    }
    flows[selected] = Flow { .. };
    for j in mem.len { mem[j] = 0; }
    for i in flows.len { if flows[i].wire_owner != 0 { return; } }
    if nic_stop() != 0 { proc_bad = true; }
    packet_id = 0;
}

fn wire_drain(p: u8[:]) {
    for i in flows.len {
        if flows[i].wire_owner != 0 {
            selected = i;
            wire_close(p[wire_slot()..wire_slot()+CHANNEL]);
        }
    }
}

fn wire_open(wire_buffer: u8[:], at: i64, kind: i64, ip: i64, port: i64, immediate: bool) -> i64 {
    // Keep the diagnostic net-double contract (third connect is EBUSY).
    let limit = if net_port != 0 && kind != 0 { 2 } else { flows.len };
    if kind == 0 {
        for i in flows.len {
            if flows[i].local_port == port && flows[i].protocol == TCP { return -98; }
        }
    }
    if NET+ENDPOINTS*SLOT > WIRE_AT || WIRE_AT+flows.len*CHANNEL > DISK_AT || DATA_AT+PACKET > CHANNEL { return -12; }
    var other = -1;
    selected = 0;
    for i in limit {
        if flows[i].wire_owner == 0 { selected = i; break; }
    }
    if flows[selected].wire_owner != 0 { return -16; }
    for i in flows.len { if flows[i].wire_owner != 0 { other = i; } }
    let mem = wire_buffer[wire_slot()..wire_slot()+CHANNEL];
    if other < 0 {
        if nic_start() != 0 { return -19; }
    }
    flows[selected].wire_owner = at;
    flows[selected].remote_ip = ip;
    flows[selected].remote_port = port;
    flows[selected].protocol = if kind == 2 { UDP } else { TCP };
    flows[selected].listening = kind == 0;
    flows[selected].opening = kind == 1;
    var random: u64[2] = [0;2];
    if !random_pair(random) { return -5; }
    port_seed = (port_seed+1+(random[0] & 8191) as i64)%16384;
    for k in flows.len+1 {
        var used = false;
        let local = 49152+(port_seed+k)%16384;
        for i in flows.len { if flows[i].local_port == local { used = true; } }
        if !used { flows[selected].local_port = local; break; }
    }
    let seq = (random[1] & 0xffffffff) as i64;
    clear_pair(random[0]);
    if other < 0 {
        var found = false;
        for k in 3 {
            if arp_send(mem,true) != 0 { return -5; }
            for j in 200000 {
                let n = nic_recv(mem[0]);
                if n < 0 { return n; }
                if n > 0 && arp_receive(mem,n) { found = true; break; }
            }
            if found { break; }
        }
        if !found { return -113; }
    } else {
        for j in 6 { mem[MAC_AT+j] = wire_buffer[WIRE_AT+other*CHANNEL+MAC_AT+j]; }
    }
    if kind == 0 { flows[selected].local_port = port; return 0; }
    if kind == 2 { return 0; }
    flows[selected].snd = seq;
    if transmit(mem,2,0) != 0 { return -5; }
    flows[selected].snd = (seq+1) & 0xffffffff;
    flows[selected].retry_at = nic_ticks()+(if console_boot { 100 as u64 } else { 50 as u64 });
    if immediate { return -115; }
    return wire_wait(wire_buffer,4,false);
}

fn wire_io(buf: u8[:], p: u8[:], op: u64, ptr: u64, n: u64, immediate: bool, peek: bool) -> i64 {
    let mem = p[wire_slot()..wire_slot()+CHANNEL];
    if op == 42 { return if flows[selected].opening { -114 } else { -106 }; }
    if op != 0 && op != 1 && op != 44 && op != 45 { return -95; }
    let udp = flows[selected].protocol == UDP;
    if n == 0 && !udp { return 0; }
    if op == 1 || op == 44 {
        if flows[selected].write_closed { return -32; }
        if udp && n > 1472 { return -90; }
        let wait = wire_wait(p,4,immediate);
        if wait != 0 { return wait; }
        var length = if n > 1472 { 1472 } else { n as i64 };
        if !udp {
            if length > 960 { length = 960; }
            if length > flows[selected].peer_window { length = flows[selected].peer_window; }
        }
        if length != 0 && !user_span(buf,ptr,length as u64,false) { return -14; }
        let start = if udp { 42 } else { 54 };
        for i in length { mem[1536+start+i] = buf[copy_source(buf,(ptr as i64)+i)]; }
        let status = transmit(mem,24,length);
        if status != 0 { return status; }
        if !udp {
            flows[selected].snd = (flows[selected].snd+length) & 0xffffffff;
            flows[selected].pending_tx = length;
            flows[selected].attempts = 0;
            flows[selected].retry_at = nic_ticks()+50;
            for i in length { mem[3104+i] = mem[1536+start+i]; }
        }
        return length;
    }
    let wait = wire_wait(p,1,immediate);
    if wait != 0 { return wait; }
    let flow = flows[selected];
    if flow.unread == 0 || n == 0 {
        if udp && !peek { flows[selected].empty_datagram = false; flows[selected].unread = 0; }
        return 0;
    }
    let count = if n < flow.unread as u64 { n as i64 } else { flow.unread };
    if copy_out(buf,ptr,mem[flow.pos_rx..flow.pos_rx+count]) != 0 { return -14; }
    if !peek {
        flows[selected].pos_rx += count;
        flows[selected].unread = if udp { 0 } else { flow.unread-count };
    }
    return count;
}
