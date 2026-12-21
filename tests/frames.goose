// This file is inserted into an isolated test build before connecting.
// No user syscall, network peer or boot parameter selects synthetic frames.
fn frame_tests(m: u8[:], wire_buffer: u8[:]) -> bool {
    var seed: i64 = 0x41564953;
    for i in 64 { m[i] = 0; }
    station(m,0);
    set_be(m,12,0x806);
    set_ip(m,14,0x00010800);
    set_be(m,18,0x0604);
    set_be(m,20,2);
    set_ip(m,28,HOST_IP);
    station(m,32);
    set_ip(m,38,SELF_IP);
    if !arp_receive(m,42) || arp_receive(m,41) { return false; }
    m[28] = 0;
    if arp_receive(m,42) { return false; }
    m[28] = 10;
    m[22] = 2;
    if arp_receive(m,42) { return false; }

    for round in 2 {
        let proto = if round == 0 { UDP } else { TCP };
        let start = if proto == UDP { 42 } else { 54 };
        let end = start+7;
        for i in 64 { m[i] = 0; }
        station(m,0);
        set_be(m,12,0x800);
        m[14] = 0x45;
        set_be(m,16,end-14);
        m[22] = 64;
        m[23] = proto as u8;
        set_ip(m,26,HOST_IP);
        set_ip(m,30,SELF_IP);
        set_be(m,24,net_sum(m,14,20,0));
        set_be(m,34,8080);
        set_be(m,36,50000);
        if proto == TCP {
            m[46] = 0x50;
            m[47] = 16;
        } else { set_be(m,38,end-34); }
        for i in 7 {
            seed = (1664525*seed+1013904223) & 0xffffffff;
            m[start+i] = (seed>>24) as u8;
        }
        let check = if proto == UDP { 40 } else { 50 };
        set_be(m,check,net_sum(m,34,end-34,pseudo(proto,end-34,HOST_IP)));
        if packet_body(m,end,proto,50000,8080,HOST_IP) != start { return false; }
        if packet_body(m,end,proto,50000,8080,HOST_IP+1) != -1 { return false; }
        for k in end {
            if packet_body(m,k,proto,50000,8080,HOST_IP) >= 0 { return false; }
        }
        if packet_body(m,1515,proto,50000,8080,HOST_IP) >= 0 { return false; }
        if packet_body(m,end,proto,50001,8080,HOST_IP) != -3 { return false; }
        for j in 64 {
            seed = (1664525*seed+1013904223) & 0xffffffff;
            let idx = start+seed%7;
            let mask = (1<<((seed>>10)%8)) as u8;
            m[idx] = m[idx]^mask;
            if packet_body(m,end,proto,50000,8080,HOST_IP) >= 0 { return false; }
            m[idx] = m[idx]^mask;
        }
        m[0] = 0;
        if packet_body(m,end,proto,50000,8080,HOST_IP) != -1 { return false; }
        station(m,0);
        m[22] = 1;
        if packet_body(m,end,proto,50000,8080,HOST_IP) != -2 { return false; }
        m[22] = 64;
        m[20] = 0x20;
        set_be(m,24,0);
        set_be(m,24,net_sum(m,14,20,0));
        if packet_body(m,end,proto,50000,8080,HOST_IP) != -2 { return false; }
    }
    if !serial_ok(16,7,7) || serial_ok(16,8,7) || serial_ok(18,7,7) { return false; }
    // An eleventh arrival must not overwrite the oldest unconsumed frame.
    let other = wire_buffer[WIRE_AT+CHANNEL..WIRE_AT+2*CHANNEL];
    for i in 11 {
        m[0] = (i+1) as u8;
        park_frame(wire_buffer,1,m,42);
    }
    if flows[1].queued != 10 || other[4098] != 1 { return false; }
    selected = 1;
    for i in 10 {
        if next_frame(wire_buffer,other) != 42 || other[0] != (i+1) as u8 { return false; }
    }
    selected = 0;
    for i in CHANNEL { other[i] = 0; }
    for i in 4096 { m[i] = 0; }
    return true;
}
