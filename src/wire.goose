import src.process;

// Two flows share one NIC and a fixed, boot-selected host route.
// The disk workspace is free in this mutually exclusive boot mode.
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
let CHANNEL = 20480;
let QUEUE = 10;
struct Flow {
    pending_tx: i64 = 0,
    peer_window: i64 = 0,
    wire_owner: i64 = 0,
    local_port: i64 = 0,
    protocol: i64 = 0,
    snd: i64 = 0,
    rcv: i64 = 0,
    unread: i64 = 0,
    pos_rx: i64 = 0,
    eof_rx: bool = false,
    head: i64 = 0,
    queued: i64 = 0
}
var flows: Flow[2];
var selected: i64;
var port_seed: i64;

fn select_wire(at: i64) -> bool {
    for i in flows.len {
        if flows[i].wire_owner == at { selected = i; return true; }
    }
    return false;
}

fn wire_slot() -> i64 { return DISK_AT+selected*CHANNEL; }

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
    let peer = 1-selected;
    let dest = flows[peer];
    if n < 42 || dest.wire_owner == 0 ||
       packet_body(mem,n,dest.protocol,dest.local_port,net_port) < 0 { return n; }
    park_frame(wire_buffer,peer,mem,n);
    return 0;
}

fn park_frame(wire_buffer: u8[:], peer: i64, mem: const u8[:], n: i64) {
    let dest = flows[peer];
    if dest.queued < QUEUE {
        let at = DISK_AT+(if peer == 1 { CHANNEL } else { 0 })+4096+1536*((dest.head+dest.queued)%QUEUE);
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

fn pseudo(proto: i64, length: i64) -> i64 {
    return (SELF_IP>>16)+(SELF_IP & 65535)+(HOST_IP>>16)+(HOST_IP & 65535)+proto+length;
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
    let hlen = if flows[selected].protocol == UDP { 8 } else { if flags == 2 { 24 } else { 20 } };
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
    set_ip(tx,30,HOST_IP);
    set_be(tx,24,net_sum(tx,14,20,0));
    set_be(tx,34,flows[selected].local_port);
    set_be(tx,36,net_port);
    if flows[selected].protocol == UDP {
        set_be(tx,38,size);
        let sum = net_sum(tx,34,size,pseudo(UDP,size));
        set_be(tx,40,if sum == 0 { 65535 } else { sum });
    } else {
        set_ip(tx,38,flows[selected].snd);
        set_ip(tx,42,flows[selected].rcv);
        tx[46] = (hlen*4) as u8;
        tx[47] = flags as u8;
        set_be(tx,48,5840);
        if flags == 2 { set_ip(tx,54,0x020405b4); }
        set_be(tx,50,net_sum(tx,34,size,pseudo(TCP,size)));
    }
    return nic_send(tx[0],34+size);
}

// Returns the payload offset. Accept no fragments, IP options or offloaded
// checksums. All lengths come from this frame, never from a previous packet.
fn packet_body(rx: const u8[:], n: i64, proto: i64, local: i64, remote: i64) -> i64 {
    if n < 34 || n > PACKET || get_ip(rx,0) != 0x52540012 || get_be(rx,4) != 0x3456 ||
       get_be(rx,12) != 0x800 || rx[14] != 0x45 || rx[23] != proto ||
       get_ip(rx,26) != HOST_IP || get_ip(rx,30) != SELF_IP { return -1; }
    let size = get_be(rx,16)-20;
    if size < 8 || size+34 > n || (get_be(rx,20) & 0xbfff) != 0 ||
       net_sum(rx,14,20,0) != 0 { return -2; }
    if get_be(rx,34) != remote || get_be(rx,36) != local { return -3; }
    if proto == UDP {
        if get_be(rx,38) != size { return -4; }
        if get_be(rx,40) != 0 && net_sum(rx,34,size,pseudo(UDP,size)) != 0 { return -5; }
        return 42;
    }
    if proto != TCP || size < 20 { return -6; }
    let h = ((rx[46] as i64)>>4)*4;
    if h < 20 || h > size { return -7; }
    if net_sum(rx,34,size,pseudo(TCP,size)) != 0 { return -8; }
    return 34+h;
}

fn serial_ok(flags: i64, seq: i64, want: i64) -> bool {
    return (flags & 2) == 0 && seq == want;
}

fn receive_packet(wire_buffer: u8[:], mem: u8[:], opening: bool) -> i64 {
    // Bound polling and duplicate ACKs even if a peer sends only junk.
    let start_tick = nic_ticks();
    for round in 8000000 {
        if (round & 255) == 0 && nic_ticks()-start_tick >= 4 { return -110; }
        let n = next_frame(wire_buffer,mem);
        if n < 0 { return n; }
        if n == 0 { continue; }
        if arp_receive(mem,n) { continue; }
        let start = packet_body(mem,n,flows[selected].protocol,flows[selected].local_port,net_port);
        if start < 0 { continue; }
        let count = 14+get_be(mem,16)-start;
        if flows[selected].protocol == TCP {
            let flags = mem[47] as i64;
            let seq = get_ip(mem,38);
            if (flags & 16) == 0 || get_ip(mem,42) != flows[selected].snd { continue; }
            if (flags & 4) != 0 { return if opening { -111 } else { -104 }; }
            if opening {
                if (flags & 3) != 2 || count != 0 { continue; }
                flows[selected].peer_window = get_be(mem,48);
                flows[selected].rcv = (seq+1) & 0xffffffff;
                return transmit(mem,16,0);
            }
            if !serial_ok(flags,seq,flows[selected].rcv) {
                if transmit(mem,16,0) != 0 { return -5; }
                continue;
            }
            flows[selected].pending_tx = 0;
            flows[selected].peer_window = get_be(mem,48);
            flows[selected].eof_rx = (flags & 1) != 0;
            if count == 0 && !flows[selected].eof_rx { continue; }
            flows[selected].rcv = (flows[selected].rcv+count+(if flows[selected].eof_rx { 1 } else { 0 })) & 0xffffffff;
            if transmit(mem,16,0) != 0 { return -5; }
        }
        flows[selected].unread = count;
        flows[selected].pos_rx = start;
        return 0;
    }
    return -110;
}

fn wire_close(mem: u8[:]) {
    if flows[selected].wire_owner != 0 && flows[selected].protocol == TCP && flows[selected].rcv != 0 {
        // Close is best effort. A failed FIN still requires a device reset.
        if transmit(mem,17,0) == 0 { flows[selected].snd = (flows[selected].snd+1) & 0xffffffff; }
    }
    flows[selected] = Flow { .. };
    for j in mem.len { mem[j] = 0; }
    if flows[1-selected].wire_owner == 0 {
        if nic_stop() != 0 { proc_bad = true; }
        packet_id = 0;
    }
}

fn wire_drain(p: u8[:]) {
    for i in flows.len {
        if flows[i].wire_owner != 0 {
            selected = i;
            wire_close(p[wire_slot()..wire_slot()+CHANNEL]);
        }
    }
    for i in 2*CHANNEL { p[DISK_AT+i] = 0; }
}

fn wire_open(wire_buffer: u8[:], at: i64, kind: i64) -> i64 {
    selected = if flows[0].wire_owner == 0 { 0 } else { 1 };
    if flows[selected].wire_owner != 0 { return -16; }
    let first = flows[1-selected].wire_owner == 0;
    let mem = wire_buffer[wire_slot()..wire_slot()+CHANNEL];
    if first {
        if nic_start() != 0 { return -19; }
    }
    flows[selected].wire_owner = at;
    port_seed = (port_seed+1)%8192;
    flows[selected].local_port = 49664+port_seed;
    if flows[selected].local_port == flows[1-selected].local_port { flows[selected].local_port = 49152; }
    flows[selected].protocol = if kind == 1 { TCP } else { UDP };
    if first {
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
        for j in 6 { mem[MAC_AT+j] = wire_buffer[DISK_AT+(1-selected)*CHANNEL+MAC_AT+j]; }
    }
    if flows[selected].protocol == UDP { return 0; }
    for i in 3 {
        flows[selected].snd = 0x41420000+module_index*65536;
        if transmit(mem,2,0) != 0 { return -5; }
        flows[selected].snd += 1;
        let status = receive_packet(wire_buffer,mem,true);
        if status != -110 { return status; }
    }
    return -110;
}

fn wire_io(buf: u8[:], wire_buffer: u8[:], op: u64, ptr: u64, n: u64) -> i64 {
    let mem = wire_buffer[wire_slot()..wire_slot()+CHANNEL];
    if op == 42 { return -106; }
    if op != 0 && op != 1 && op != 44 && op != 45 { return -95; }
    if n == 0 { return 0; }
    if op == 1 || op == 44 {
        if n > 1460 || (flows[selected].protocol == TCP && n > 960) { return -90; }
        if flows[selected].protocol == TCP && (flows[selected].pending_tx != 0 || n > flows[selected].peer_window as u64) { return -11; }
        if !user_span(buf,ptr,n,false) { return -14; }
        let start = if flows[selected].protocol == UDP { 42 } else { 54 };
        for i in (n as i64) { mem[1536+start+i] = buf[copy_source(buf,(ptr as i64)+i)]; }
        let status = transmit(mem,24,n as i64);
        if status != 0 { return status; }
        if flows[selected].protocol == TCP {
            flows[selected].snd = (flows[selected].snd+(n as i64)) & 0xffffffff;
            flows[selected].pending_tx = n as i64;
            for i in flows[selected].pending_tx { mem[3104+i] = mem[1536+start+i]; }
        }
        return n as i64;
    }
    if flows[selected].unread == 0 && !flows[selected].eof_rx {
        var status = receive_packet(wire_buffer,mem,false);
        for attempt in 2 {
            if status != -110 || flows[selected].pending_tx == 0 { break; }
            // A single outstanding segment. Keep its sequence number and
            // private payload until an in-window acknowledgment arrives.
            for j in flows[selected].pending_tx { mem[1536+54+j] = mem[3104+j]; }
            flows[selected].snd = (flows[selected].snd+0x100000000-flows[selected].pending_tx) & 0xffffffff;
            status = transmit(mem,24,flows[selected].pending_tx);
            flows[selected].snd = (flows[selected].snd+flows[selected].pending_tx) & 0xffffffff;
            if status != 0 { return status; }
            status = receive_packet(wire_buffer,mem,false);
        }
        if status != 0 { return status; }
    }
    if flows[selected].unread == 0 { return 0; }
    let count = if n < flows[selected].unread as u64 { n as i64 } else { flows[selected].unread };
    if copy_out(buf,ptr,mem[flows[selected].pos_rx..flows[selected].pos_rx+count]) != 0 { return -14; }
    flows[selected].pos_rx += count;
    flows[selected].unread = if flows[selected].protocol == UDP { 0 } else { flows[selected].unread-count };
    return count;
}
