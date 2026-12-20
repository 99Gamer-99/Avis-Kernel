// Interactive boot is explicit. Only the original process with no runnable
// children can wait for a human. Other modules still use bounded read_keys.
extern fn tty_input() -> i64;
extern fn pit_count() -> u64;
var tty_cr: bool;
var tty_shift: i64;
var tty_e0: bool;

fn terminal_char() -> i64 {
    let plain = "  1234567890-=  qwertyuiop[]  asdfghjkl;'` \\zxcvbnm,./";
    let upper = "  !@#$%^&*()_+  QWERTYUIOP{}  ASDFGHJKL:\"~ |ZXCVBNM<>?";
    let v = tty_input();
    if v < 0 { tty_cr = false; tty_e0 = false; tty_shift = 0; return -1; }
    if v >= 256 {
        let ch = v-256;
        let pair = tty_cr && ch == 10;
        tty_cr = ch == 13;
        if pair { return 0; }
        // A serial NUL is data, unlike the "no character" scan-code event.
        if ch == 0 { return -1; }
        return if tty_cr { 10 } else { ch };
    }
    if tty_e0 { tty_e0 = false; return 0; }
    if v == 224 { tty_e0 = true; return 0; }
    if v == 42 || v == 54 { tty_shift |= if v == 42 { 1 } else { 2 }; }
    if v == 170 || v == 182 { tty_shift &= if v == 170 { 2 } else { 1 }; }
    if v == 1 || v == 15 { return -1; } // Escape or Tab
    if v == 14 { return 8; }
    if v == 28 { return 10; }
    if v == 57 { return 32; }
    if v >= plain.len || plain[v] == 32 { return 0; }
    if tty_shift != 0 { return upper[v]; }
    return plain[v];
}


fn terminal_read(buf: u8[:], address: u64, length: u64) -> i64 {
    if length == 0 { return 0; }
    let cap = if length > 256 { 256 } else { length as i64 };
    if !user_span(buf,address,cap as u64,true) { return -14; }
    var line: u8[256] = [0;256];
    var used = 0;
    var rejected = 0;
    var events = 0;
    loop {
        // Even a stream without line endings must leave the kernel.
        if events == 4096 { return -5; }
        events += 1;
        let ch = terminal_char();
        if ch == 3 { serial_text("^C\n"); return -4; }
        if ch == 4 && used == 0 && rejected == 0 { return 0; }
        if ch == 10 {
            serial_write(10);
            // Never submit a different command by dropping invalid bytes.
            if rejected != 0 { return rejected; }
            line[used] = 10;
            for j in used+1 {
                let dest = copy_source(buf,(address as i64)+j);
                if dest < 0 { return -14; }
                buf[dest] = line[j];
            }
            return used+1;
        }
        if rejected != 0 || ch == 0 { continue; }
        if ch == 8 || ch == 127 {
            if used > 0 { used -= 1; line[used] = 0; serial_write(8); }
        } else if ch >= 32 && ch <= 126 {
            if used+1 >= cap { rejected = -90; continue; }
            line[used] = ch as u8;
            used += 1;
            serial_write(ch as u8);
        } else { rejected = -84; }
    }
}

fn os_name(buf: u8[:], at: u64) -> i64 {
    var info: u8[390] = [0;390];
    let name = "Avis";
    let node = "avis";
    let release = "0.1";
    let ver = "Goose";
    let machine = "x86_64";
    for j in name.len { info[j] = name[j]; }
    for j in node.len { info[65+j] = node[j]; }
    for j in release.len { info[130+j] = release[j]; }
    for j in ver.len { info[195+j] = ver[j]; }
    for j in machine.len { info[260+j] = machine[j]; }
    return copy_out(buf,at,info);
}

fn uptime(buf: u8[:], clock: u64, at: u64) -> i64 {
    if clock != 1 { return -22; }
    let ticks = pit_count();
    var ts: u8[16] = [0;16];
    put64(ts,0,ticks/100);
    put64(ts,8,(ticks%100)*10000000);
    return copy_out(buf,at,ts);
}

fn root_name(buf: u8[:], at: u64, len: u64) -> i64 {
    if len < 2 { return -34; }
    var root: u8[2] = [47,0];
    if copy_out(buf,at,root) != 0 { return -14; }
    return 2;
}

// linux_dirent64. Cursor 0 and 1 name dot and dot-dot. Higher cursors
// traverse node slots once, so holes and short buffers cannot skip a name.
fn dir_read(buf: u8[:], data: const u8[:], a: u64, b: u64, c: u64) -> i64 {
    if a < 3 || a >= FD_CAP { return -9; }
    let fd = a as i64;
    let id = handles[fd].node-1;
    let total = if disk_boot { disk_count() } else { fs_count };
    if id < 0 || id >= total { return -9; }
    if nodes[id].kind != 2 { return -20; }
    if !permits(fd,FD_LOOKUP) { return -13; }
    var offset = handles[fd].pos;
    var written = 0;
    var row: u8[88] = [0;88];
    while offset <= total {
        var current = id;
        var width = 1;
        if offset == 1 { current = nodes[id].parent; width = 2; }
        if offset >= 2 {
            current = offset-1;
            if nodes[current].kind == 0 || nodes[current].parent != id { offset += 1; continue; }
            width = nodes[current].width;
        }
        let size = ((20+width+7)/8)*8;
        if size > row.len || c < (size+written) as u64 {
            if written == 0 { return -22; }
            break;
        }
        for i in size { row[i] = 0; }
        put64(row,0,(current+1) as u64);
        put64(row,8,(offset+1) as u64);
        row[16] = size as u8;
        let kind = nodes[current].kind;
        row[18] = if kind == 2 { 4 } else { if kind == 3 { 10 } else { 8 } };
        for i in width { row[19+i] = if offset < 2 { 46 } else { data[nodes[current].label+i] }; }
        if b >= USER_TOP || copy_out(buf,b+(written as u64),row[0..size]) != 0 {
            if written == 0 { return -14; }
            break;
        }
        written += size;
        offset += 1;
    }
    handles[fd].pos = offset;
    return written;
}

// 1 stdin, 2 mutable filesystem, 4 fork, 8 exec, 16 network.
// Close is always possible. openat2 and openat share the final flags check.
fn class_allowed(op: u64, fd: u64) -> bool {
    if op == 0 && fd == 0 { return (task_allow & 1) != 0; }
    if op == 56 || op == 57 { return (task_allow & 4) != 0; }
    if op == 59 { return (task_allow & 8) != 0; }
    if op == EXEC_WIN { return console_boot && who != 0 && task_allow == 8; }
    if (op >= 41 && op <= 52) || ((op == 0 || op == 1) && is_socket(fd)) {
        return (task_allow & 16) != 0;
    }
    if op == 77 || op == 90 || op == 258 || op == 263 || op == 264 ||
       op == 266 || op == 268 || (op == 1 && fd >= 3) {
        return (task_allow & 2) != 0;
    }
    return true;
}

// Volatile log for one interactive family. Only store a PID, a known
// operation and errno. Never keep strings, buffers, register values or IPs.
var denials: i64[16];
var denied_total: i64;

fn record_denial(op: u64, result: i64) {
    if denied_total >= 2147483647 { return; }
    let number = if op <= 437 || op == 0x4158 || op == 0x415a || op == EXEC_WIN { op as i64 } else { 0 };
    denials[denied_total%16] = (who+1)*16777216+number*256-result;
    denied_total += 1;
}

fn audit_read(index: u64, b: u64, c: u64) -> i64 {
    if !console_boot || who != 0 || (task_allow & 1) == 0 { return -1; }
    if b != 0 || c != 0 || index > 16 { return -22; }
    if index == 16 { return denied_total; }
    let n = index as i64;
    if n >= denied_total { return -2; }
    return denials[(denied_total-1-n)%16];
}
