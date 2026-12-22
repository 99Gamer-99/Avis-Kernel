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

// Store an immutable guest name per PID, independent of argv, symlink
// spelling, descriptor reuse and the host's Multiboot module directory.
// Reserve 128 bytes for each of the 16 task slots.
var exe_names: u8[TASKS*128];
var exe_len: i64[TASKS];

fn exe_read(id: i64, offset: i64) -> u8 { return exe_names[id*128+offset]; }

fn exe_write(id: i64, offset: i64, value: u8) {
    exe_names[id*128+offset] = value;
}

fn clear_exe(id: i64) {
    for i in exe_len[id] { exe_write(id,i,0); }
    exe_len[id] = 0;
}

fn inherit_exe(id: i64, parent: i64) {
    clear_exe(id);
    exe_len[id] = exe_len[parent];
    for i in exe_len[id] { exe_write(id,i,exe_read(parent,i)); }
}

fn remember_exe(data: const u8[:], node: i64) {
    clear_exe(who);
    if node == 0 { exe_len[who] = -2; return; }
    var cur = node;
    var length = 0;
    while cur != 0 {
        length += nodes[cur].width+1;
        if length > 128 { exe_len[who] = -36; return; }
        cur = nodes[cur].parent;
    }
    exe_len[who] = length;
    cur = node;
    while cur != 0 {
        let n = nodes[cur];
        length -= n.width+1;
        exe_write(who,length,'/');
        for i in n.width { exe_write(who,length+1+i,data[n.label+i]); }
        cur = n.parent;
    }
}

fn exe_link(buf: u8[:], dir: u64, path: u64, dest: u64, size: u64) -> i64 {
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
    if exe_len[who] < 0 { return exe_len[who]; }
    let count = if size < exe_len[who] as u64 { size } else { exe_len[who] as u64 };
    if count == 0 { return -2; }
    if !user_span(buf, dest, count, true) { return -14; }
    for i in count as i64 {
        buf[copy_source(buf,(dest as i64)+i)] = exe_read(who,i);
    }
    return count as i64;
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

// The 32-byte rseq v0 ABI is per TID. Access user pages only through
// validated supervisor aliases, including on asynchronous preemption.
var seq_ptr: u64[TASKS];
// A single-use MAP_STACK reservation per TID. Only a fresh anonymous
// PROT_NONE mapping can gain RW on its suffix, never an ELF or old VMA.
var stack_base: u64[TASKS];
var stack_limit: u64[TASKS];
var seq_sig: u64[TASKS];
var signal_sp: u64[TASKS];

fn reset_local(id: i64) {
    stack_base[id] = 0;
    stack_limit[id] = 0;
    seq_ptr[id] = 0;
    seq_sig[id] = 0;
    signal_sp[id] = 0;
}

fn code_at(buf: const u8[:], ip: u64) -> bool {
    return user_span(buf,ip,1,false) && (elf64(buf,leaf_offset(ip as i64)) >> 63) == 0;
}

fn register_seq(buf: u8[:], addr: u64, size: u64, flags: u64, signature: u64) -> i64 {
    let id = current_tid()-1;
    if size != 32 || addr%32 != 0 || flags > 1 { return -22; }
    let sig = signature & 0xffffffff;
    if flags == 1 || seq_ptr[id] != 0 {
        if seq_ptr[id] != addr || addr == 0 { return -22; }
        if seq_sig[id] != sig { return -1; }
        if flags == 0 { return -16; }
    }
    if !user_span(buf,addr,32,true) { return -14; }
    let at = copy_source(buf,addr as i64);
    if flags == 1 {
        put64(buf,at,0xffffffff00000000);
        seq_ptr[id] = 0;
        seq_sig[id] = 0;
    } else {
        seq_ptr[id] = addr;
        seq_sig[id] = sig;
        put64(buf,at,0);
    }
    put64(buf,at+20,0);
    return 0;
}

// Only a validated user PC with the registered signature can be a restart
// target. Clearing the descriptor precedes any return to user mode.
fn seq_preempt(buf: u8[:], id: i64, pc: u64, cpu: u64) -> u64 {
    let ptr = seq_ptr[id];
    if ptr == 0 { return pc; }
    if !user_span(buf,ptr,32,true) { return 0; }
    let at = copy_source(buf,ptr as i64);
    let cs = elf64(buf,at+8);
    put64(buf,at,(cpu << 32) | cpu);
    if cs == 0 { return pc; }
    put64(buf,at+8,0);
    if cs%32 != 0 || !user_span(buf,cs,32,false) { return 0; }
    let off = copy_source(buf,cs as i64);
    let start = elf64(buf,off+8);
    let length = elf64(buf,off+16);
    let abort = elf64(buf,off+24);
    if elf64(buf,off) != 0 || start >= USER_TOP || length > USER_TOP-start { return 0; }
    if pc < start || pc-start >= length { return pc; }
    if !code_at(buf,abort) || (abort >= start && abort-start < length) { return 0; }
    var signature: u8[4] = [0;4];
    if !net_copy(buf,abort-4,signature) || (elf32(signature,0) as u64) != seq_sig[id] { return 0; }
    return abort;
}

// Save trusted return state in the 808-byte spare tail of the TID record.
// No user value can select kernel selectors, RFLAGS or an FXSAVE image.
// One active handler per TID. Defer nested catchable delivery until return.
let SIGNAL_AT = PAIR_AT+32;
fn enter_handler(buf: u8[:], p: u8[:], frame: u64[:], sig: i64, handler: u64) -> bool {
    let id = current_tid()-1;
    let slot = who*64+sig-1;
    var act: u8[32] = [0;32];
    read_action(slot,act);
    let tramp = elf64(act,16);
    let flags = elf64(act,8);
    if frame[20] < 640 || !code_at(buf,tramp) || !code_at(buf,handler) { return false; }
    let sp = ((frame[20]-128-448) & ~15)-8;
    let pos = id*STRIDE+SIGNAL_AT;
    let resume = seq_preempt(buf,id,frame[17],0);
    if resume == 0 || SIGNAL_AT+704 > KEY_AT { return false; }
    frame[17] = resume;
    // pretcode, ucontext (40-byte prefix, 256-byte mcontext and mask), siginfo.
    var record: u8[440] = [0;440];
    put64(record,0,tramp);
    put64(record,32,2);
    var order: u8[18] = [7,6,5,4,3,2,1,0,9,10,8,13,11,14,12,20,17,19];
    for i in 18 { put64(record,48+i*8,frame[order[i]]); }
    put64(record,192,0x001b000000000023);
    put64(record,304,blocked_bits);
    put64(record,312,sig as u64);
    put64(record,328,((task_uid as u64)<<32) | ((who+1) as u64));
    if copy_out(buf,sp,record) != 0 { return false; }
    for i in 22 { put64(p,pos+8*i,frame[i]); }
    put64(p,pos+176,blocked_bits);
    proc_save(p[pos+192]);
    signal_sp[id] = sp;
    blocked_bits |= elf64(act,24);
    if (flags & 0x40000000) == 0 { blocked_bits |= signal_bit(sig); }
    if (flags & 0x80000000) != 0 {
        for j in 32 { act[j] = 0; }
        store_action(slot,act);
    }
    frame[9] = sig as u64;
    frame[10] = sp+312;
    frame[11] = sp+8;
    frame[14] = 0;
    frame[17] = handler;
    frame[19] &= ~0x40500;
    frame[20] = sp;
    return true;
}

fn finish_handler(p: u8[:], frame: u64[:]) -> bool {
    let id = current_tid()-1;
    if signal_sp[id] == 0 || frame[20] != signal_sp[id]+8 { return false; }
    let pos = id*STRIDE+SIGNAL_AT;
    for i in 22 { frame[i] = elf64(p,pos+8*i); }
    blocked_bits = elf64(p,pos+176);
    proc_select(p[pos+192],physical(0));
    for j in 704 { p[pos+j] = 0; }
    signal_sp[id] = 0;
    return true;
}

// On a blocking syscall account before switching. Exit can already have
// handed off to another task. Never bill a successor for the old syscall.
var trap_owner: i64;
// PIT time advances during host contention. Bound the initial AD03 scan
// and each password operation separately. No new allowance via fork,
// exec, a child read, an empty line or an explicitly lowered quota.
var auth_job: bool;
extern fn disk_new_job();
fn job_expired(job_elapsed: u64) -> bool {
    if console_boot && disk_boot && !ram_boot && who == 0 &&
       tick_cap == TICK_CEILING && ((!family && command_start == 0) || auth_job) {
        return job_elapsed >= 400;
    }
    return job_elapsed >= 100;
}
export fn avis_deadline(elapsed: u64, frame: u64[:], buf: u8[:], turn: u64,
                        states: u8[:], procs: u8[:]) -> u32 {
    if !app_live { return 1; }
    // Whole module normally, one foreground job in the interactive profile.
    // Neither fork nor exec moves the start. Only PID 1 can renew a job.
    let job_elapsed = elapsed-command_start;
    if job_expired(job_elapsed) { return terminate_fault(32, 0); }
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
extern fn ap_dispatch(slot: u8&);
extern fn ap_available() -> i64;

// The BSP controls every transition. The AP holds only a user context and
// never handles a kernel request concurrently with the BSP.
export fn avis_parallel(p: u8[:],buf: u8[:]) -> u32 {
    if worker == 0 { return 0; }
    let me = current_tid()-1;
    for j in TASKS {
        let id = (ap_cursor[who]+1+j)%TASKS;
        if me == id || !member(id) || !runnable(id) { continue; }
        let base = thread_at(id);
        let s = p[base..base+FILE_AT];
        if elf64(s,REGS+120) == 257 { continue; }
        let pc = seq_preempt(buf,id,elf64(s,REGS+136),1);
        if pc == 0 { return 2; }
        put64(s,REGS+136,pc);
        ap_cursor[who] = id as u8;
        ap_dispatch(s[0]);
        return 1;
    }
    return 0;
}

// The AP has switched to the kernel page table and released the slot.
// Forward its pending syscall to the BSP or terminate on a user fault.
export fn avis_collect(p: u8[:],buf: u8[:]) -> u32 {
    let id = ap_cursor[who] as i64;
    let base = thread_at(id);
    let s = p[base..base+FILE_AT];
    let vector = elf64(s,REGS+120);
    if vector != 241 && vector != 257 {
        if vector == 0 { return 13; }
        return vector as u32;
    }
    let pc = seq_preempt(buf,id,elf64(s,REGS+136),0);
    if pc == 0 { return 14; }
    put64(s,REGS+136,pc);
    return 0;
}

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
    if exe_len[who] == 0 && !family && program_name[0] != 0 {
        exe_write(who,0,'/');
        exe_len[who] = 1;
        for i in program_name.len {
            if program_name[i] == 0 { break; }
            exe_write(who,i+1,program_name[i]);
            exe_len[who] += 1;
        }
    }
    trap_owner = who;
    if worker != 0 { expire_waits(procs,frame); }
    let legacy_open = frame[14] == 2 && (disk_boot || fs_count > 0);
    let number = if legacy_open { 257 as u64 } else { frame[14] };
    if frame[15] == 256 && (number == 60 || number == 231) {
        if number == 60 && leave_thread(buf,procs,frame) {
            return if runnable(current_tid()-1) { 0 } else { 2 };
        }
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
    if frame[15] == 32 {
        frame[17] = seq_preempt(buf,current_tid()-1,frame[17],0);
        if frame[17] == 0 { return terminate_fault(14,0); }
        return avis_deadline(elapsed,frame,buf,0,states,procs);
    }
    // Linux open(path, flags, mode) is openat(AT_FDCWD, path, flags, mode).
    let a = if legacy_open { 0xffffff9c as u64 } else { frame[9] };
    let b = if legacy_open { frame[9] } else { frame[10] };
    let c = if legacy_open { frame[10] & ~32768 } else { frame[11] };
    let d = if legacy_open { frame[11] } else { frame[5] };
    let lane = current_tid()-1;
    let grow_stack = number == 10 && c == 3 && stack_base[lane] != 0 &&
        a >= stack_base[lane] && a < stack_limit[lane] && b == stack_limit[lane]-a;
    // Don't carry reservations through other calls, replacement or unmap.
    stack_base[lane] = 0;
    stack_limit[lane] = 0;
    if number == 11 || (number == 9 && (d & 16) != 0) ||
       (number == 10 && !grow_stack) {
        for i in TASKS { stack_base[i] = 0; stack_limit[i] = 0; }
    }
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
    } else if !class_allowed(if number == 288 { 43 } else { number },a) { result = -1; }
    // The AP has stopped and dropped this CR3. Preserve live thread
    // state, but allow unrelated ranges and normal fork/exec operations.
    else if worker != 0 && ((number == 10 && !grow_stack) || number == 11 ||
            (number == 9 && (d & 16) != 0)) && thread_range_busy(procs,frame,a,b) { result = -16; }
    else if worker != 0 && number == 12 && a < heap_end as u64 { result = heap_end; }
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
    else if number == 16 { result = descriptor_ioctl(buf,procs,a,b,c); }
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
        // This profile supports queries on the calling task only.
        result = -95;
        if a == 0 || a == (who+1) as u64 || (a <= TASKS && member((a as i64)-1)) {
            result = -22;
            if b >= 8 && b <= 0xffffffff && b % 8 == 0 {
                var mask: u8[8] = [0;8];
                mask[0] = 1;
                if ap_available() != 0 { mask[0] = 3; }
                result = copy_out(buf,c,mask);
                if result == 0 { result = 8; }
            }
        }
    }
    else if number == 228 && a == 0 { result = realtime(buf,b); }
    else if number == 228 { result = uptime(buf,a,b); }
    else if number == 35 || number == 230 {
        result = if number == 35 { sleep_request(buf,1,0,a) } else { sleep_request(buf,a,b,c) };
        if result == 0 && wake_tick[lane] != 0 { frame[14] = 0; return 2; }
    }
    else if number == 24 { frame[14] = 0; return 2; }
    else if number == 202 {
        result = thread_futex(buf,a,b,c,d,frame[6]);
        if result == 0 && waiting_word[lane] != 0 {
            frame[14] = 0;
            return 2;
        }
    }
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
    else if number == 186 { result = current_tid(); }
    else if number == 15 {
        if finish_handler(procs,frame) { result = frame[14] as i64; } else { result = -22; }
    }
    else if number == 309 {
        result = -14;
        if (a == 0 || user_span(buf,a,4,true)) && (b == 0 || user_span(buf,b,4,true)) {
            if proc_word(buf,a,0) && proc_word(buf,b,0) { result = 0; }
        }
    }
    else if number == 13 { result = signal_action(buf,a,b,c,d); }
    else if number == 14 { result = signals(buf,a,b,c,d); }
    else if number == 127 {
        result = -22;
        if b == 8 {
            var pending: u8[8] = [0;8];
            put64(pending,0,pending_signals[lane] & blocked_bits);
            result = copy_out(buf,a,pending);
        }
    } else if number == 62 || number == 200 || number == 234 {
        let target = if number == 200 { (who+1) as u64 } else { a };
        let dest = if number == 62 { current_tid() as u64 } else { if number == 200 { a } else { b } };
        result = signal_send(number,target,dest,if number == 234 { c } else { b });
    } else if number == 118 || number == 120 {
        let id = if number == 118 { task_uid } else { task_gid };
        result = -14;
        if user_span(buf,a,4,true) && user_span(buf,b,4,true) && user_span(buf,c,4,true) &&
           proc_word(buf,a,id) && proc_word(buf,b,id) && proc_word(buf,c,id) { result = 0; }
    }
    else if (number >= 41 && number <= 52) || number == 54 || number == 55 || number == 288 ||
        (is_socket(a) && (number == 0 || number == 1 || number == 3 || number == 72)) {
        result = local_socket(buf,procs,number,a,b,c,d,frame[7],frame[6]);
        // Blocking calls restart at the verified two-byte SYSCALL instruction.
        // Bound retries even if the peer never runs or exits without sending.
        let retry = who*STRIDE+4;
        let nowait = (number == 44 || number == 45) && (d & 64) != 0;
        if result == -11 && !nowait && (family || (worker != 0 && leader_gone == 0)) && is_socket(a) && procs[handles[a as i64].pos+14] == 0 &&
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
        else { result = start_thread(buf,procs,frame); }
    } else if number == EXEC_WIN && (b != 0 || c != 0 || d != 0) {
        result = -22;
    } else if number == 59 || number == EXEC_WIN || number == EXEC_BUFFER {
        result = replace_image(buf,states,procs,frame,a,b,c);
        if packed || number == EXEC_BUFFER { tmp_release(buf,states); }
        for j in STRIDE { procs[TASKS*STRIDE+j] = 0; }
        if !family {
            for j in KEY_AT { if j < SIGNAL_AT || signal_sp[who] == 0 { procs[j] = 0; } }
        }
        if result == 0 { return 0; }
    } else if number == 61 {
        result = -22;
        if d == 0 { result = wait_child(buf,procs,a,b,c); }
        if waiting_pid[lane] != 0 { frame[15] = 257; return 2; }
        if procs[who*STRIDE] == WAIT { return 2; }
    } else if (pie || console_boot) && number == 20 {
        result = console_vector(buf,a,b,c);
    } else if fs_count > 0 && mode_call(number) {
        result = path_mode(buf,buf[fs_start..fs_start+fs_size],number,a,b,c);
    } else if number == 89 || number == 267 {
        let dir = if number == 89 { 0xffffff9c as u64 } else { a };
        let path = if number == 89 { a } else { b };
        let target = if number == 89 { b } else { c };
        let limit = if number == 89 { c } else { d };
        result = exe_link(buf,dir,path,target,limit);
        if !disk_boot && fs_count > 0 && (result == -2 || result == -9) {
            result = avfs_link(buf,dir,path,target,limit);
        }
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
                if result > 1 && tick_cap == TICK_CEILING && !job_expired(elapsed-command_start) {
                    auth_job = disk_boot && number == 0x415c;
                    disk_new_job();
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
        // x86-64 MAP_STACK is a hint. Only accept private anonymous
        // stacks. Keep the original VMA checks for permissions and quota.
        let flags = if d == 0x20022 && (c & 4) == 0 { 0x22 as u64 } else { if pie { d & ~0x800 } else { d } };
        result = vm_map(buf,states,a,b,c,flags,frame[7],frame[6],available_pages(procs));
        if result > 0 && d == 0x20022 && c == 0 {
            stack_base[lane] = result as u64;
            stack_limit[lane] = (result as u64)+b;
        }
    } else if number == 11 || (number == 10 && vm_owns(a as i64)) {
        result = vm_range(buf,states,a,b,c,number == 11,grow_stack);
    } else if number == 10 {
        result = restrict_pages(buf, a, b, c);
    } else if number == 12 {
        result = move_break(buf, states, a,available_pages(procs));
    } else if number == 158 {
        result = fs_control(buf, a, b);
    } else if number == 218 {
        result = -14;
        if user_span(buf, a, 4, true) { clear_tid = a; result = 1+who;
            if worker_live != 0 { result = current_tid(); }
        }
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
        result = register_seq(buf,a,b,c,d);
    }
    let tid = current_tid()-1;
    let deliver = pending_signals[tid] & ~blocked_bits;
    if deliver != 0 {
        var sig = 1;
        if (deliver & 256) != 0 { sig = 9; }
        while (deliver & signal_bit(sig)) == 0 { sig += 1; }
        let handler = action_handler(who*64+sig-1);
        if handler > 1 {
            frame[14] = result as u64;
            if signal_sp[tid] != 0 { return 0; }
            pending_signals[tid] &= ~signal_bit(sig);
            if enter_handler(buf,procs,frame,sig,handler) { return 0; }
            sig = 11;
        }
        if who == 0 { app_status = 128+sig; }
        if family && has_peer(procs) {
            if who == 0 { root_retired = true; }
            return child_end(buf,states,procs,frame,sig);
        }
        app_live = false;
        return 1;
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
