import src.netfiles;
import src.keyboard;
import src.terminal;

// Only the host root contains buf, a supervisor-only view of the owned frames.
// Recheck the entire translation, ignoring only hardware accessed/dirty bits.
fn copy_source(buf: const u8[:], va: i64) -> i64 {
    if va < USER_BASE || va >= USER_TOP { return -1; }
    if vm_table != 0 && vm_owns(va) { return vm_source(buf,va); }
    let table = pts[va >> 21] as i64;
    if table < 3 || table >= nframes { return -1; }
    let mask = ~(0x60 as u64);
    if (elf64(buf, 0) & mask) != ((physical(1) as u64) | 7) ||
       (elf64(buf, PAGE) & mask) != ((physical(2) as u64) | 7) ||
       (elf64(buf, 2*PAGE+8*(va >> 21)) & mask) != ((physical(table) as u64) | 7) { return -1; }
    let pte = elf64(buf, table*PAGE + 8*((va / PAGE) & 511));
    if (pte & 5) != 5 { return -1; }
    let base = pte & 0x000ffffffffff000;
    // Tables precede all user frames in the window.
    var i = nframes - 1;
    while i >= first_leaf {
        if (physical(i) as u64) == base { return i * PAGE + va % PAGE; }
        i -= 1;
    }
    return -1;
}

var bounce: u8[256];

fn console_write(buf: const u8[:], fd: u64, address: u64, length: u64) -> i64 {
    if fd != 1 && fd != 2 { return -9; }
    if length == 0 { return 0; }
    if length > 0x7fffffffffffffff { return -22; }
    if address < USER_BASE || address >= USER_TOP || length > USER_TOP - address { return -14; }
    let start = address as i64;
    let stop = start + (length as i64);
    // Preflight every page before emitting any bytes. There is one owner
    // and no remapping, scheduling or allocation while an export is live.
    var pos = start;
    while pos < stop {
        if copy_source(buf, pos) < 0 { return -14; }
        pos += PAGE - pos % PAGE;
    }
    pos = start;
    while pos < stop {
        let src = copy_source(buf, pos);
        if src < 0 { return -14; }
        var part = PAGE - pos % PAGE;
        if part > stop - pos { part = stop - pos; }
        if part > bounce.len { part = bounce.len; }
        // Interactive text follows the shell's ASCII display policy even
        // for independent programs. Non-interactive streams remain binary.
        for i in part {
            let ch = buf[src+i];
            if console_boot && ch != 10 && (ch < 32 || ch > 126) { bounce[i] = '?'; }
            else { bounce[i] = ch; }
        }
        serial_write_str(bounce[0], part);
        for i in part { bounce[i] = 0; }
        pos += part;
    }
    return length as i64;
}

// ld.so reports missing dependencies to fd 2 through writev. Validate all
// vector descriptors and payloads before committing the first byte.
fn console_vector(buf: const u8[:], fd: u64, base: u64, count: u64) -> i64 {
    if fd != 1 && fd != 2 { return -9; }
    if count > 16 { return -22; }
    if count == 0 { return 0; }
    if !user_span(buf,base,count*16,false) { return -14; }
    var desc: u8[256] = [0; 256];
    var total = 0;
    for i in (count as i64) {
        for j in 16 { desc[16*i+j] = buf[copy_source(buf,(base as i64)+16*i+j)]; }
        let addr = elf64(desc,i*16);
        let n = elf64(desc,i*16+8);
        if n > (65536-total) as u64 { return -22; }
        if n != 0 && !user_span(buf,addr,n,false) { return -14; }
        total += n as i64;
    }
    for i in (count as i64) {
        let len = console_write(buf,fd,elf64(desc,i*16),elf64(desc,i*16+8));
        if len < 0 { return len; }
    }
    return total;
}

extern fn app_set_fs(address: u64);
extern fn app_get_fs() -> u64;

fn leaf_offset(va: i64) -> i64 {
    if vm_owns(va) { return VM_PT+8*((va-VM_BASE)/PAGE); }
    return (pts[va >> 21] as i64)*PAGE + 8*((va / PAGE) & 511);
}

// All-or-nothing preflight. User virtual addresses are never dereferenced.
fn user_span(buf: const u8[:], address: u64, length: u64, write: bool) -> bool {
    if address < USER_BASE || address >= USER_TOP || length == 0 || length > USER_TOP-address { return false; }
    var pos = address as i64;
    while pos < (address+length) as i64 {
        if copy_source(buf, pos) < 0 { return false; }
        if write && (elf64(buf, leaf_offset(pos)) & 2) == 0 { return false; }
        pos += PAGE - pos % PAGE;
    }
    return true;
}

fn copy_out(buf: u8[:], address: u64, bytes: const u8[:]) -> i64 {
    if !user_span(buf, address, bytes.len as u64, true) { return -14; }
    var i = 0;
    while i < bytes.len {
        let dest = copy_source(buf, (address as i64)+i);
        if dest < 0 { return -14; }
        var part = PAGE - dest % PAGE;
        if part > bytes.len-i { part = bytes.len-i; }
        for j in part { buf[dest+j] = bytes[i+j]; }
        i += part;
    }
    return 0;
}

fn console_stat(buf: u8[:], fd: u64, address: u64) -> i64 {
    if fd != 1 && fd != 2 && !(console_boot && fd == 0) { return -9; }
    var stat: u8[144] = [0; 144];
    put64(stat, 16, 1);
    put64(stat, 24, 0x2190);
    put64(stat, 56, PAGE);
    return copy_out(buf, address, stat);
}

fn stack_limit(buf: u8[:], pid: u64, resource: u64, change: u64, out: u64) -> i64 {
    if (pid != 0 && pid != 1) || change != 0 { return -1; }
    if resource != 3 && resource != 7 { return -22; }
    let amount = if resource == 3 { STACK_PAGES*PAGE + console_extra_pages()*PAGE } else { if fs_count > 0 || fd_ceiling < FD_CAP { fd_ceiling } else { 3 } };
    var limits: u8[16] = [0; 16];
    put64(limits, 0, amount as u64);
    put64(limits, 8, amount as u64);
    return copy_out(buf, out, limits);
}

fn fs_control(buf: u8[:], code: u64, arg: u64) -> i64 {
    if code == 0x1002 {
        if arg < USER_BASE || arg >= USER_TOP { return -1; }
        if !user_span(buf, arg, 1, false) { return -14; }
        app_set_fs(arg);
        return 0;
    }
    if code != 0x1003 { return -22; }
    var value: u8[8] = [0; 8];
    put64(value, 0, app_get_fs());
    return copy_out(buf, arg, value);
}

fn exe_link(buf: const u8[:], dir: u64, path: u64, dest: u64, size: u64) -> i64 {
    if dir != 0xffffff9c && dir != ~99 { return -9; }
    if size == 0 || size > 0x7fffffff { return -22; }
    let name = "/proc/self/exe";
    for i in name.len+1 {
        if path < USER_BASE || path >= USER_TOP { return -14; }
        let src = copy_source(buf, (path as i64)+i);
        if src < 0 { return -14; }
        let expected = if i < name.len { name[i] } else { 0 };
        if buf[src] != expected { return -2; }
    }
    if !user_span(buf, dest, size, true) { return -14; }
    // No file namespace. Do not manufacture a path or touch the buffer.
    return -2;
}

// Collect the entire sample before copying anything to user memory.
fn startup_bytes(buf: u8[:], dest: u64, size: u64, flags: u64) -> i64 {
    if size > 16 || flags > 1 { return -22; }
    if size == 0 { return 0; }
    var bytes: u8[16] = [0; 16];
    var seeds: u64[2] = [0; 2];
    if !random_pair(seeds) { return -11; }
    put64(bytes, 0, seeds[0]);
    put64(bytes, 8, seeds[1]);
    let rc = send_sample(buf,dest,bytes,size);
    clear_sample(bytes[0]);
    clear_pair(seeds[0]);
    return rc;
}

fn send_sample(buf: u8[:], dest: u64, bytes: const u8[:], size: u64) -> i64 {
    if copy_out(buf, dest, bytes[0..size as i64]) != 0 { return -14; }
    return size as i64;
}

fn restrict_pages(buf: u8[:], address: u64, length: u64, prot: u64) -> i64 {
    if address % PAGE != 0 || length == 0 || prot > 7 { return -22; }
    if address < USER_BASE || address >= USER_TOP || length > USER_TOP-address { return -1; }
    // Ordinary x86 leaves are readable. Do not approximate PROT_NONE.
    if (prot & 1) == 0 || (prot & 6) == 6 { return -1; }
    let nx = (1 as u64) << 63;
    let pages = ((length as i64)+PAGE-1) / PAGE;
    for i in pages {
        let va = (address as i64)+i*PAGE;
        if copy_source(buf, va) < 0 { return -14; }
        let old = elf64(buf, leaf_offset(va));
        if (prot & 2) != 0 && (old & 2) == 0 { return -1; }
        if (prot & 4) != 0 && (old & nx) != 0 { return -1; }
    }
    // Validate the entire range first. app_resume reloads CR3 before iretq.
    for i in pages {
        let offset = leaf_offset((address as i64)+i*PAGE);
        var pte = elf64(buf, offset);
        if (prot & 2) == 0 { pte &= ~2; }
        if (prot & 4) == 0 { pte |= nx; }
        put64(buf, offset, pte);
    }
    return 0;
}

fn move_break(buf: u8[:], states: u8[:], requested: u64, available: i64) -> i64 {
    if requested < heap_base as u64 || requested > (heap_base+HEAP_PAGES*PAGE) as u64 ||
       requested > LOAD_END { return heap_end; }
    let target = requested as i64;
    let old = (heap_end+PAGE-1)/PAGE;
    let next = (target+PAGE-1)/PAGE;
    let count = nframes+next-old;
    if count > MAX_FRAMES || count*PAGE > buf.len { return heap_end; }
    if next > old {
        if private_pages()+next-old > page_cap || private_pages()+next-old > available { return heap_end; }
        // Allocate all frames before publishing the first new leaf.
        for i in next-old {
            let addr = take_page(states);
            if addr == 0 {
                for j in i {
                    if !give_page(states, physical(nframes+j)) { return -1; }
                    set_pfn(nframes+j,0);
                }
                return heap_end;
            }
            set_pfn(nframes+i,(addr/PAGE) as u32);
        }
        map_owned(count);
        for i in next-old {
            let index = nframes+i;
            for j in PAGE { buf[index*PAGE+j] = 0; }
            install(buf, (old+i)*PAGE, index, 6);
        }
    } else if next < old {
        for i in old-next {
            let index = count+i;
            put64(buf, leaf_offset((next+i)*PAGE), 0);
            for j in PAGE { buf[index*PAGE+j] = 0; }
        }
        map_owned(count);
        for i in old-next {
            let addr = physical(count+i);
            if !give_page(states, addr) || give_page(states, addr) { return -1; }
            set_pfn(count+i,0);
        }
    }
    nframes = count;
    heap_end = target;
    return heap_end;
}

fn terminate_fault(vector: i64, error: u64) -> u32 {
    app_live = false;
    app_fault = if vector == 0 { 256 } else { vector };
    app_error = error;
    return 1;
}

// Avis-only call 0x4156. Query or tighten both ceilings on the caller.
// Zero leaves a field unchanged. Validate both before committing either.
fn quota(op: u64, pages: u64, ticks: u64) -> i64 {
    if op == 0 {
        if pages > page_cap as u64 || ticks > tick_cap { return -1; }
        if (pages != 0 && pages < private_pages() as u64) ||
           (ticks != 0 && ticks <= spent) { return -22; }
        if pages != 0 { page_cap = pages as i64; }
        if ticks != 0 { tick_cap = ticks; }
        return 0;
    }
    if pages != 0 || ticks != 0 { return -22; }
    if op == 1 { return page_cap; }
    if op == 2 { return tick_cap as i64; }
    if op == 3 { return private_pages(); }
    if op == 4 { return spent as i64; }
    return -22;
}

// On a blocking syscall account before switching. Exit can already have
// handed off to another task. Never bill a successor for the old syscall.
var trap_owner: i64;
export fn avis_deadline(elapsed: u64, frame: u64[:], buf: u8[:], turn: u64,
                        states: u8[:], procs: u8[:]) -> u32 {
    if !app_live { return 1; }
    // Whole module normally, one foreground job in the interactive profile.
    // Neither fork nor exec moves the start. Only PID 1 can renew a job.
    let job_elapsed = elapsed-command_start;
    if job_elapsed >= 100 { return terminate_fault(32, 0); }
    let delta = elapsed-accounted;
    accounted = elapsed;
    if who == trap_owner {
        spent += delta;
        if tick_cap < TICK_CEILING && spent >= tick_cap {
            if family && has_peer(procs) {
                if who == 0 { root_retired = true; app_fault = 32; app_error = 0; }
                return child_end(buf,states,procs,frame,24);
            }
            if root_retired { app_live = false; return 1; }
            return terminate_fault(32,0);
        }
    }
    if turn == 2 { return rotate(buf,procs,frame); }
    if who != trap_owner { return 0; }
    return rotate(buf,procs,frame);
}

// Normalized 22-word CPU frame. Vector 256 is internal to LSTAR.
// RAX=14, RDI=9, RSI=10, RDX=11, R10=5, R8=7, R9=6.
export fn avis_app_event(frame: u64[:], buf: u8[:], elapsed: u64, states: u8[:], procs: u8[:]) -> u32 {
    if frame.len != 22 || !app_live || frame[18] != 0x23 || frame[21] != 0x1b {
        return terminate_fault(13, 0);
    }
    if frame[15] != 32 && frame[15] != 256 {
        if family && has_peer(procs) {
            if who == 0 {
                root_retired = true;
                app_fault = if frame[15] == 0 { 256 } else { frame[15] as i64 };
                app_error = frame[16];
            }
            return child_end(buf,states,procs,frame,if frame[15] == 6 { 4 } else { 11 });
        }
        return terminate_fault(frame[15] as i64, frame[16]);
    }
    trap_owner = who;
    let legacy_open = frame[14] == 2 && (disk_boot || fs_count > 0);
    let number = if legacy_open { 257 as u64 } else { frame[14] };
    if frame[15] == 256 && (number == 60 || number == 231) {
        if who == 0 { app_status = (frame[9] & 255) as i64; }
        if family && has_peer(procs) {
            if who == 0 { root_retired = true; }
            return child_end(buf,states,procs,frame,((frame[9] & 255) as i64)*256);
        }
        app_live = false;
        return 1;
    }
    if frame[17] < USER_BASE || frame[17] >= USER_TOP || frame[20] >= USER_TOP ||
       (frame[19] & 0x7200) != 0x200 { return terminate_fault(13, 0); }
    if frame[15] == 32 { return avis_deadline(elapsed,frame,buf,0,states,procs); }
    // Linux open(path, flags, mode) is openat(AT_FDCWD, path, flags, mode).
    let a = if legacy_open { 0xffffff9c as u64 } else { frame[9] };
    let b = if legacy_open { frame[9] } else { frame[10] };
    let c = if legacy_open { frame[10] & ~32768 } else { frame[11] };
    let d = if legacy_open { frame[11] } else { frame[5] };
    var result = -38;
    if win_image {
        result = -1;
        if number == 0x4159 { result = win_write(buf,a,b,c,d); }
    } else if a < 3 && (number == 0 || number == 1 || number == 3 || number == 5 || number == 20) &&
       (stdio_open & (1 << (a as i64))) == 0 { result = -9; }
    else if number == 3 && a < 3 {
        stdio_open &= ~(1 << (a as i64));
        result = 0;
    } else if number == 0x4158 {
        result = -22;
        if a == 0 && b == 0 { result = task_allow; }
        if a == 1 && b <= 31 {
            result = -1;
            if (b & (task_allow as u64)) == b { task_allow = b as i64; result = 0; }
        }
    } else if number == 0x415a {
        result = audit_read(a,b,c);
    } else if (virtual_fd(a) && (number == 19 || number == 20)) ||
              (number == 19 && console_boot && disk_boot && !ram_boot && a >= 3 && a < FD_CAP && handles[a as i64].node != 0) {
        result = file_vector(buf,procs,number,a,b,c);
    } else if virtual_fd(a) && (number == 0 || number == 1 || number == 3 || number == 5 || number == 72) {
        result = device_io(buf,number,a as i64,b,c);
    } else if !class_allowed(number,a) { result = -1; }
    else if console_boot && fs_boot && (number == 258 || number == 263 ||
        number == 264 || number == 266 || number == 77) { result = -30; }
    else if number == 290 && (task_allow & 16) != 0 { result = event_open(procs,a,b); }
    else if number == 7 { result = net_poll(buf,procs,a,b,c); }
    else if number == 23 { result = net_select(buf,procs,a,b,c,d,frame[7]); }
    else if number == 39 { result = who+1; }
    else if number == 63 { result = os_name(buf,a); }
    else if stream_boot && number == 0 && a >= 3 && a < FD_CAP && handles[a as i64].node == 2 {
        result = stream_read(buf,procs[DISK_AT..procs.len],a as i64,b,c);
    }
    else if number == 16 && console_boot && a < 3 { result = terminal_info(buf,a,b,c); }
    else if number == 262 && console_boot && a < 3 && d == 0x1000 {
        // newfstatat(fd, "", ..., AT_EMPTY_PATH) on a terminal.
        result = -9;
        if (stdio_open & (1 << (a as i64))) != 0 {
            result = -14;
            if user_span(buf,b,1,false) {
                result = -20;
                if buf[copy_source(buf,b as i64)] == 0 { result = console_stat(buf,a,c); }
            }
        }
    }
    // The BIOS terminal uses the same standard descriptors as AVFS.
    else if number == 72 && console_boot && disk_boot && a < 3 { result = avfs_fcntl(procs,a,b,c); }
    // One primary group, no supplemental group list to copy.
    else if number == 115 && console_boot { result = if (a & 0x80000000) != 0 { -22 } else { 0 }; }
    else if number == 72 && !disk_boot && fs_count > 0 && !is_socket(a) { result = avfs_fcntl(procs,a,b,c); }
    else if number == 79 { result = root_name(buf,a,b); }
    else if number == 204 {
        // User tasks are scheduled only on CPU 0, including the duo build.
        // This profile supports queries on the calling task only.
        result = -95;
        if a == 0 || a == (who+1) as u64 {
            result = -22;
            if b >= 8 && b <= 0xffffffff && b % 8 == 0 {
                var mask: u8[8] = [0;8];
                mask[0] = 1;
                result = copy_out(buf,c,mask);
                if result == 0 { result = 8; }
            }
        }
    }
    else if number == 228 && a == 0 && disk_boot && !ram_boot { result = realtime(buf,b); }
    else if number == 228 { result = uptime(buf,a,b); }
    else if number == 35 || number == 230 {
        result = if number == 35 { sleep_request(buf,1,0,a) } else { sleep_request(buf,a,b,c) };
        if result == 0 && wake_tick[who] != 0 { frame[14] = 0; return 2; }
    }
    else if number == 24 { frame[14] = 0; return 2; }
    else if number == 217 && !disk_boot {
        result = -9;
        if fs_count > 0 { result = dir_read(buf,buf[fs_start..fs_start+fs_size],a,b,c); }
    }
    else if number == 0x4156 { result = quota(a,b,c); }
    else if number == 0x4157 { result = fd_limit(a,b); }
    else if number == 102 || number == 107 { result = task_uid; }
    else if number == 104 || number == 108 { result = task_gid; }
    else if number == 105 { result = if a == task_uid as u64 { 0 } else { -1 }; }
    else if number == 106 { result = if a == task_gid as u64 { 0 } else { -1 }; }
    else if number == 95 { result = creation_mask as i64; creation_mask = a & 511; }
    else if number == 110 { result = procs[who*STRIDE+1]; }
    else if number == 14 { result = signals(buf,a,b,c,d); }
    else if (number >= 41 && number <= 52) || number == 54 || number == 55 ||
        (is_socket(a) && (number == 0 || number == 1 || number == 3 || number == 72)) {
        result = local_socket(buf,procs,number,a,b,c,d,frame[7],frame[6]);
        // Blocking calls restart at the verified two-byte SYSCALL instruction.
        // Bound retries even if the peer never runs or exits without sending.
        let retry = who*STRIDE+4;
        if result == -11 && family && is_socket(a) && procs[handles[a as i64].pos+14] == 0 &&
           !select_wire(handles[a as i64].pos) && procs[retry] < 16 && frame[17] >= USER_BASE+2 {
            let ip = frame[17] as i64;
            let x = copy_source(buf,ip-2);
            let y = copy_source(buf,ip-1);
            if x >= 0 && y >= 0 && buf[x] == 15 && buf[y] == 5 {
                procs[retry] += 1;
                frame[17] -= 2;
                return 2;
            }
        }
        procs[retry] = 0;
    }
    else if net_port != 0 && (number == 56 || number == 57 || number == 59) { result = -95; }
    else if disk_boot && (number == 217 || mode_call(number) || number == 257 || number == 437 || number == 258 || number == 264 || number == 266 ||
        number == 263 || (number == 267 && a >= 3 && a < FD_CAP) || number == 77 ||
        number == 74 || number == 75 || (a >= 3 && (number == 0 || number == 1 ||
        number == 3 || number == 8 || number == 5))) {

        if number == 263 || number == 264 { disk_held = foreign_nodes(procs); }
        if ram_boot {
            if !tmp_reserve(buf,states) { result = -12; }
            else { result = disk_call(buf,buf[TMP_AT..TMP_AT+TMP_PAGES*PAGE],number,a,b,c,d); }
        } else { result = disk_call(buf,procs[DISK_AT..procs.len],number,a,b,c,d); }
        disk_held = 0;
    }
    else if number == 57 { result = fork_process(buf,states,procs,frame,17,0); }
    else if number == 56 {
        result = -22;
        if b == 0 { result = fork_process(buf,states,procs,frame,a,if a == 17 { 0 } else { d }); }
    } else if number == EXEC_WIN && (b != 0 || c != 0 || d != 0) {
        result = -22;
    } else if number == 59 || number == EXEC_WIN || number == EXEC_BUFFER {
        result = replace_image(buf,states,procs,frame,a,b,c);
        if packed || number == EXEC_BUFFER { tmp_release(buf,states); }
        for j in STRIDE { procs[TASKS*STRIDE+j] = 0; }
        if !family { for j in KEY_AT { procs[j] = 0; } }
        if result == 0 { return 0; }
    } else if number == 61 {
        result = -22;
        if d == 0 { result = wait_child(buf,procs,a,b,c); }
        if procs[who*STRIDE] == WAIT { return 2; }
    } else if (pie || console_boot) && number == 20 {
        result = console_vector(buf,a,b,c);
    } else if fs_count > 0 && mode_call(number) {
        result = path_mode(buf,buf[fs_start..fs_start+fs_size],number,a,b,c);
    } else if !disk_boot && fs_count > 0 && (number == 89 || number == 267) {
        if number == 89 { result = avfs_link(buf,0xffffff9c,a,b,c); }
        else { result = avfs_link(buf,a,b,c,d); }
    } else if !disk_boot && fs_count > 0 && number == 262 {
        let len = read_path(buf,b);
        result = len;
        if len >= 0 {
            result = walk_entry(buf[fs_start..fs_start+fs_size],a,len,0,(d & 256) != 0);
            if result >= 0 {
                if (d & ~0x900) != 0 { result = -22; }
                else { result = ro_stat(buf,result,c); }
            }
        }
    } else if (number == 257 || number == 437) && fs_count > 0 {
        result = open_request(buf,buf[fs_start..fs_start+fs_size],number,a,b,c,d);
    } else if number == 0x415d {
        result = -1;
        if console_boot && who == 0 && (task_allow & 1) != 0 && (!family || !has_peer(procs)) {
            result = -9;
            if (stdio_open & 3) == 3 { result = private_view(buf,a,b,c,d); }
        }
    } else if number == 0x415c && (!console_boot || (task_allow & 1) == 0 || who != 0) {
        result = -1;
    } else if number == 0x415c && (a != 0 || d != 0) { result = -22; }
    else if number == 0x415c && (stdio_open & 1) == 0 { result = -9; }
    else if (number == 0 || number == 0x415c) && a == 0 {
        if console_boot {
            result = -11;
            if who == 0 && (!family || !has_peer(procs)) {
                result = terminal_read(buf,b,c,number == 0);
                // Do not renew explicit lower quotas, short reads, interrupts,
                // overlong input, empty lines or reads that failed validation.
                if result > 1 && tick_cap == TICK_CEILING && elapsed-command_start < TICK_CEILING {
                    command_start = elapsed;
                    sleep_charge = 0;
                    spent = 0;
                }
            } else if number == 0 && foreground_reader(procs) {
                result = terminal_read(buf,b,c,true);
            }
        } else { result = read_keys(buf,b,c); }
    } else if number == 0 || number == 3 || number == 8 || (number == 5 && a >= 3) {
        result = ro_io(buf,number,a,b,c);
    } else if number == 1 {
        result = console_write(buf, frame[9], frame[10], frame[11]);
    } else if number == 5 {
        result = console_stat(buf, a, b);
    } else if number == 9 {
        // ld.so still passes the legacy MAP_DENYWRITE flag on private loads.
        result = vm_map(buf,states,a,b,c,if pie { d & ~0x800 } else { d },frame[7],frame[6],available_pages(procs));
    } else if number == 11 || (number == 10 && vm_owns(a as i64)) {
        result = vm_range(buf,states,a,b,c,number == 11);
    } else if number == 10 {
        result = restrict_pages(buf, a, b, c);
    } else if number == 12 {
        result = move_break(buf, states, a,available_pages(procs));
    } else if number == 158 {
        result = fs_control(buf, a, b);
    } else if number == 218 {
        result = -14;
        if user_span(buf, a, 4, true) { clear_tid = a; result = 1+who; }
    } else if number == 267 {
        result = exe_link(buf, a, b, c, d);
    } else if number == 273 {
        result = -22;
        if b == 24 {
            result = -14;
            if user_span(buf, a, 24, false) { robust_head = a; result = 0; }
        }
    } else if number == 302 {
        result = stack_limit(buf, a, b, c, d);
    } else if number == 318 {
        result = startup_bytes(buf, a, b, c);
    } else if number == 334 {
        // No restartable sequences. Let libc select its fallback.
        result = -38;
    }
    if result >= 0 && a >= 3 && a < FD_CAP &&
       (number == 0 || number == 1 || number == 3 || number == 8 || number == 19 || number == 217) {
        share_file(procs,a as i64,-1,number == 3);
    }
    if console_boot && (result == -1 || result == -13 || result == -30) {
        record_denial(number,result);
    }
    frame[14] = result as u64;
    return 0;
}
