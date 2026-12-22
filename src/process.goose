import src.vma;

// One 36 KiB slot per PID in the supervisor workspace. The first 128 bytes
// hold lifecycle and accounting, then registers, FP, file table, PT indices,
// and finally up to MAX_FRAMES physical frame addresses. PID zero is never published.

let REGS = 128;
let FP_AT = 304;
let FILE_AT = 816;
let PT_AT = 1584;
let PFN_AT = 2096;
let RUN = 1;
let WAIT = 2;
let DEAD = 3;
var who: i64;
var family: bool;
var root_retired: bool;

// Active counters belong to the current PID, never its stale record.
// A zombie occupies a PID but owns no frames. Only the BSP may switch tasks, never
// during admission or allocation.
fn available_pages(p: const u8[:]) -> i64 {
    var remaining = pool_pages;
    if family {
        for i in TASKS {
            let at = i*STRIDE;
            if i != who && (p[at] == RUN || p[at] == WAIT) {
                remaining -= (elf64(p,at+16)+elf64(p,at+104)+2*elf64(p,at+88)) as i64;
            }
        }
    }
    return remaining;
}

fn has_peer(p: const u8[:]) -> bool {
    for i in TASKS {
        if i != who && (p[i*STRIDE] == RUN || p[i*STRIDE] == WAIT) { return true; }
    }
    return false;
}
// Syscall classes are per task. Save in a previously unused byte before
// the wait status. Fork inherits and exec cannot expand these rights.
var task_allow: i64;
var stdio_open: i64;
var blocked_bits: u64;
var proc_bad: bool;
extern fn proc_copy(dest: u8&, src: const u8&);
extern fn proc_save(dest: u8&);
extern fn proc_select(src: const u8&, root: i64);

// Linux x86-64 dispositions belong to the group. Each bank is at most 4 KiB.
// The high byte of sa_flags is stored alongside the low SA_SIGINFO bit.
// Executable addresses have already been checked against USER_TOP (1 GiB).
var handlers_by_tid: u32[TASKS*64];
var action_low: u8[TASKS*64];
var actions: u8[TASKS*64];
var sigmask_a: u64[512];
var sigmask_b: u64[512];
var restorer_a: u64[512];
var restorer_b: u64[512];

fn action_handler(at: i64) -> u64 {
    return handlers_by_tid[at];
}

fn read_action(at: i64, rec: u8[:]) {
    put64(rec,0,action_handler(at));
    put64(rec,8,((actions[at] as u64)<<24) | action_low[at]);
    put64(rec,16,if at < 512 { restorer_a[at] } else { restorer_b[at-512] });
    put64(rec,24,if at < 512 { sigmask_a[at] } else { sigmask_b[at-512] });
}

fn store_action(at: i64, rec: const u8[:]) {
    actions[at] = rec[11];
    action_low[at] = rec[8];
    handlers_by_tid[at] = elf32(rec,0) as u32;
    if at < 512 {
        restorer_a[at] = elf64(rec,16);
        sigmask_a[at] = elf64(rec,24);
    } else {
        restorer_b[at-512] = elf64(rec,16);
        sigmask_b[at-512] = elf64(rec,24);
    }
}

fn reset_actions(id: i64, parent: i64) {
    var rec: u8[32] = [0;32];
    for i in 64 {
        if parent >= 0 { read_action(parent*64+i,rec); }
        store_action(id*64+i,rec);
    }
    reset_local(id);
    pending_signals[id] = 0;
}

var pending_signals: u64[TASKS];

fn signal_bit(sig: i64) -> u64 { return (1 as u64) << (sig-1); }

fn signal_action(buf: u8[:], sig: u64, input: u64, old: u64, size: u64) -> i64 {
    if size != 8 || sig == 0 || sig > 64 { return -22; }
    let at = who*64+(sig as i64)-1;
    var data: u8[32] = [0;32];
    if input != 0 {
        if sig == 9 || sig == 19 { return -22; }
        if !net_copy(buf,input,data) { return -14; }
        let handler = elf64(data,0);
        let flags = elf64(data,8);
        if (flags & ~0xd4000004) != 0 { return -95; }
        if handler > 1 {
            if (flags & 0x4000000) == 0 { return -95; }
            if !code_at(buf,handler) || !code_at(buf,elf64(data,16)) { return -14; }
        }
        put64(data,24,elf64(data,24) & ~0x40100);
    }
    if old != 0 {
        var previous: u8[32] = [0;32];
        read_action(at,previous);
        if copy_out(buf,old,previous) != 0 { return -14; }
    }
    if input != 0 {
        store_action(at,data);
        if elf64(data,0) == 1 {
            pending_signals[who] &= ~signal_bit(sig as i64);
            for id in TASKS { if member(id) { pending_signals[id] &= ~signal_bit(sig as i64); } }
        }
    }
    return 0;
}

// A process owns its VM, open files, signal dispositions and quota. Reserve
// a TID slot per helper, never a waitable PID or a private VM. The first
// helper also holds the inactive leader registers (not its file table).
let THREAD_SLOT = 4;
var worker: u8;
var worker_live: u8;
var leader_gone: u8;

fn current_tid() -> i64 {
    if worker_live != 0 { return (worker_live as i64)+1; }
    return who+1;
}

fn signal_send(op: u64, target: u64, thread_id: u64, sig: u64) -> i64 {
    if sig > 64 { return -22; }
    if op != 62 && (thread_id == 0 || thread_id > 0x7fffffff) { return -22; }
    if op == 234 && (target == 0 || target > 0x7fffffff) { return -22; }
    if target != (who+1) as u64 || thread_id != current_tid() as u64 { return -3; }
    if sig == 0 { return 0; }
    let n = sig as i64;
    let handler = action_handler(who*64+n-1);
    if handler == 1 || (handler == 0 && (n == 17 || n == 18 || n == 23 || n == 28)) { return 0; }
    // Job control has no resumable STOP state yet.
    if handler == 0 && n >= 19 && n <= 22 { return -95; }
    pending_signals[(thread_id as i64)-1] |= signal_bit(n);
    return 0;
}

fn signals(buf: u8[:], how: u64, set: u64, prev: u64, size: u64) -> i64 {
    if size != 8 || (set != 0 && how > 2) { return -22; }
    var next = blocked_bits;
    var data: u8[8] = [0; 8];
    if set != 0 {
        if !user_span(buf,set,8,false) { return -14; }
        for i in 8 { data[i] = buf[copy_source(buf,(set as i64)+i)]; }
        let bits = elf64(data,0) & ~0x40100;
        if how == 0 { next |= bits; }
        else if how == 1 { next &= ~bits; }
        else { next = bits; }
    }
    if prev != 0 {
        put64(data,0,blocked_bits);
        if copy_out(buf,prev,data) != 0 { return -14; }
    }
    blocked_bits = next;
    return 0;
}

// The last three host aliases are private work pages. They never become
// application mappings. Allocate a separate PT and record page even for a
// sparse child. Unpublished frames are unwound from the copied record page.
let CHILD_PT = 4605;
let CHILD_LIST = 4606;
let CHILD_PAGE = 4607;
let VM_AT = 35840;

fn free_saved_vm(buf: u8[:], states: u8[:], s: u8[:]) {
    let count = elf64(s,88) as i64;
    for g in count {
        let pt = elf64(s,VM_AT+16*g) as i64;
        let list = elf64(s,VM_AT+16*g+8) as i64;
        vm_alias(CHILD_LIST,list);
        for i in 512 {
            let pa = (elf64(buf,VM_PT+CHILD_LIST*PAGE+8*i) & ~7) as i64;
            if pa == 0 { continue; }
            vm_alias(CHILD_PAGE,pa);
            vm_free(buf,states,CHILD_PAGE,pa);
        }
        vm_free(buf,states,CHILD_LIST,list);
        vm_alias(CHILD_PT,pt);
        vm_free(buf,states,CHILD_PT,pt);
    }
    if vm_table == 0 { vm_alias(0,0); }
    put64(s,88,0);
    put64(s,104,0);
}

fn clone_vm(buf: u8[:], states: u8[:], child: u8[:]) -> bool {
    put64(child,88,0);
    for g in groups {
        let pt = take_page(states);
        let list = take_page(states);
        if pt == 0 || list == 0 {
            if pt != 0 && !give_page(states,pt) { proc_bad = true; }
            if list != 0 && !give_page(states,list) { proc_bad = true; }
            free_saved_vm(buf,states,child);
            return false;
        }
        put64(child,VM_AT+16*g,pt as u64);
        put64(child,VM_AT+16*g+8,list as u64);
        put64(child,88,(g+1) as u64);
        vm_alias(CHILD_PT,pt);
        vm_alias(CHILD_LIST,list);
        vm_wipe(buf,VM_PT+CHILD_PT*PAGE);
        vm_wipe(buf,VM_PT+CHILD_LIST*PAGE);
        for j in 512 {
            let i = 512*g+j;
            let rec = elf64(buf,VM_LIST+8*i);
            if rec == 0 { continue; }
            let phys = take_page(states);
            if phys == 0 {
                vm_alias(CHILD_PAGE,0);
                free_saved_vm(buf,states,child);
                return false;
            }
            vm_alias(CHILD_PAGE,phys);
            proc_copy(buf[VM_PT+CHILD_PAGE*PAGE],buf[VM_DATA+i*PAGE]);
            let newrec = (phys as u64) | (rec & 7);
            put64(buf,VM_PT+CHILD_LIST*PAGE+8*j,newrec);
            put64(buf,VM_PT+CHILD_PT*PAGE+8*j,vm_leaf(newrec));
        }
        vm_alias(CHILD_PAGE,elf64(child,PFN_AT+16) as i64);
        put64(buf,VM_PT+CHILD_PAGE*PAGE+8*(VM_DIR+g),(pt as u64) | 7);
        for i in 3 { vm_alias(CHILD_PT+i,0); }
    }
    return true;
}

fn select_vm(buf: const u8[:], s: const u8[:]) {
    let count = elf64(s,88) as i64;
    if groups == count && (count == 0 || vm_table == elf64(s,VM_AT) as i64) { return; }
    for i in groups*512 {
        if elf64(buf,VM_LIST+8*i) != 0 { vm_alias(i+2*VM_GROUPS,0); }
    }
    while groups > 0 {
        groups -= 1;
        vm_alias(VM_GROUPS+groups,0);
        vm_alias(groups,0);
        tables[groups] = 0;
        records[groups] = 0;
    }
    groups = count;
    vm_used = elf64(s,104) as i64;
    for g in groups {
        tables[g] = elf64(s,VM_AT+16*g) as i64;
        records[g] = elf64(s,VM_AT+16*g+8) as i64;
        vm_alias(g,tables[g]);
        vm_alias(g+VM_GROUPS,records[g]);
    }
    vm_table = tables[0];
    for i in groups*512 {
        let pa = (elf64(buf,VM_LIST+8*i) & ~7) as i64;
        if pa != 0 { vm_alias(i+2*VM_GROUPS,pa); }
    }
}

// The last 64 bytes of each slot are live even before the first fork.
// A nonzero key identifies one open description across fork and fcntl.
// Never derive a key from an fd or PID that could be closed and reused.
let KEY_AT = STRIDE-2*FD_CAP;
fn cursor_key(p: u8[:], fd: i64) -> i64 {
    let index = who*STRIDE+KEY_AT+2*fd;
    let old = elf16(p,index);
    if old != 0 { return old; }
    var used: u8[TASKS*FD_CAP+1] = [0;TASKS*FD_CAP+1];
    for i in TASKS {
        if i != who && p[i*STRIDE] != RUN && p[i*STRIDE] != WAIT { continue; }
        for j in FD_CAP { used[elf16(p,i*STRIDE+KEY_AT+2*j)] = 1; }
    }
    // The source itself has no key, so at least one is available.
    var key = 1;
    while used[key] != 0 { key += 1; }
    short_store(p,index,key);
    return key;
}

fn duplicate_file(p: u8[:], fd: i64, minimum: u64, cloexec: bool) -> i64 {
    if minimum >= fd_ceiling as u64 { return -22; }
    for j in fd_ceiling {
        if j < 3 || j < minimum as i64 || handles[j].node != 0 || handles[j].pos != 0 { continue; }
        let key = cursor_key(p,fd);
        short_store(p,who*STRIDE+KEY_AT+2*j,key);
        handles[j] = handles[fd];
        handles[j].cloexec = cloexec;
        disk_flags[j] = disk_flags[fd];
        return j;
    }
    return -24;
}

fn share_file(p: u8[:], fd: i64, add: i64, close: bool) {
    let index = who*STRIDE+KEY_AT+2*fd;
    if close { short_store(p,index,0); return; }
    if add >= 0 {
        let tag = cursor_key(p,fd);
        short_store(p,add*STRIDE+KEY_AT+2*fd,tag);
        return;
    }
    let key = elf16(p,index);
    if key == 0 { return; }
    for i in TASKS {
        if i != who && p[i*STRIDE] != RUN && p[i*STRIDE] != WAIT { continue; }
        for j in FD_CAP {
            if elf16(p,i*STRIDE+KEY_AT+2*j) != key { continue; }
            if !close && i != who { put64(p,i*STRIDE+FILE_AT+24*j+8,handles[fd].pos as u64); }
            else { handles[j].pos = handles[fd].pos; }
        }
    }
}

fn foreign_nodes(p: const u8[:]) -> i64 {
    var mask = 0;
    for i in TASKS {
        if who == i || (p[i*STRIDE] != WAIT && p[i*STRIDE] != RUN) { continue; }
        for j in FD_CAP {
            let node = elf64(p,i*STRIDE+FILE_AT+24*j);
            if node > 0 && node <= 33 { mask |= 1 << ((node as i64)-1); }
        }
    }
    return mask;
}

// Group state follows the active VM. The spare 24 bytes follow the eight
// table/record pairs and end well before the descriptor keys at KEY_AT.
let PAIR_AT = VM_AT+16*VM_GROUPS;
fn save_task(s: u8[:], frame: const u64[:]) {
    s[PAIR_AT] = worker;
    s[PAIR_AT+1] = worker_live;
    s[PAIR_AT+2] = leader_gone;
    s[5] = task_allow as u8;
    s[6] = stdio_open as u8;
    s[7] = if win_image { 1 } else { 0 };
    put64(s,16,nframes as u64);
    put64(s,24,first_leaf as u64);
    put64(s,32,heap_base as u64);
    put64(s,40,heap_end as u64);
    put64(s,48,app_get_fs());
    put64(s,56,clear_tid);
    put64(s,64,robust_head);
    put64(s,72,blocked_bits);
    put64(s,80,creation_mask);
    put64(s,88,groups as u64);
    for g in groups {
        put64(s,VM_AT+16*g,tables[g] as u64);
        put64(s,VM_AT+16*g+8,records[g] as u64);
    }
    s[96] = if pie { 1 } else { 0 };
    put64(s,104,vm_used as u64);
    put64(s,112,page_cap as u64);
    put64(s,120,tick_cap);
    s[97] = if spent > 255 { 255 } else { spent as u8 };
    short_store(s,98,task_uid);
    short_store(s,100,task_gid);
    s[102] = ((USER_TOP-PAGE-STACK_END)/PAGE) as u8;
    s[103] = (VM_DIR-256) as u8;
    for i in 22 { put64(s,REGS+8*i,frame[i]); }
    proc_save(s[FP_AT]);
    for i in FD_CAP {
        let at = FILE_AT+24*i;
        put64(s,at,handles[i].node as u64);
        put64(s,at+8,handles[i].pos as u64);
        s[at+17] = disk_flags[i];
        s[at+20] = handles[i].rights;
        s[at+16] = if handles[i].cloexec { 1 } else { 0 };
    }
    for i in pts.len { s[PT_AT+i] = pts[i]; }
    for i in nframes { put64(s,PFN_AT+i*8,physical(i) as u64); }
}

fn restore_task(s: const u8[:], frame: u64[:]) {
    worker = s[PAIR_AT];
    worker_live = s[PAIR_AT+1];
    leader_gone = s[PAIR_AT+2];
    task_allow = s[5];
    stdio_open = s[6];
    win_image = s[7] != 0;
    pie = s[96] != 0;
    page_cap = elf64(s,112) as i64;
    tick_cap = elf64(s,120);
    spent = s[97];
    task_uid = elf16(s,98);
    task_gid = elf16(s,100);
    use_layout(s[102],s[103]);
    nframes = elf64(s,16) as i64;
    first_leaf = elf64(s,24) as i64;
    heap_base = elf64(s,32) as i64;
    heap_end = elf64(s,40) as i64;
    app_set_fs(elf64(s,48));
    clear_tid = elf64(s,56);
    robust_head = elf64(s,64);
    blocked_bits = elf64(s,72);
    creation_mask = elf64(s,80);
    for i in 22 { frame[i] = elf64(s,REGS+8*i); }
    for i in FD_CAP {
        let at = FILE_AT+24*i;
        disk_flags[i] = s[at+17];
        handles[i] = Handle { elf64(s,at) as i64, elf64(s,at+8) as i64, s[at+16] != 0, s[at+20] };
    }
    for i in pts.len { pts[i] = s[PT_AT+i]; }
    for i in nframes { set_pfn(i,(elf64(s,PFN_AT+i*8) >> 12) as u32); }
    map_owned(nframes);
    proc_select(s[FP_AT],physical(0));
}

fn proc_word(buf: u8[:], addr: u64, value: i64) -> bool {
    if addr == 0 { return true; }
    var bytes: u8[4] = [0; 4];
    for i in 4 { bytes[i] = ((value >> (8*i)) & 255) as u8; }
    return copy_out(buf,addr,bytes) == 0;
}

// No kernel stacks or PTE copies. The inactive context holds FS, clear-tid,
// robust list, signal mask, normalized trap frame and FXSAVE image.
fn store_thread(s: u8[:], frame: const u64[:]) {
    put64(s,8,app_get_fs());
    put64(s,16,clear_tid);
    put64(s,24,robust_head);
    put64(s,32,blocked_bits);
    for k in 22 { put64(s,REGS+k*8,frame[k]); }
    proc_save(s[FP_AT]);
}

var group_of: u8[TASKS];
var thread_top: u64[TASKS];
var waiting_word: u64[TASKS];
var waiting_mask: u64[TASKS];
var ap_cursor: u8[TASKS];
// waiting_pid stores a normalized positive PID or -1 for wait-any.
// wake_tick belongs to a TID, ready_at to the whole process.
var waiting_pid: i64[TASKS];
var ready_at: u64[TASKS];

fn member(id: i64) -> bool { return group_of[id] == who+1; }

fn runnable(id: i64) -> bool {
    if waiting_word[id] != 0 || wake_tick[id] != 0 || waiting_pid[id] != 0 { return false; }
    if id == who { return leader_gone == 0; }
    return member(id);
}

fn next_lane(from: i64) -> i64 {
    for j in TASKS-1 {
        let id = (from+j+1)%TASKS;
        if runnable(id) { return id; }
    }
    return -1;
}

fn thread_at(id: i64) -> i64 {
    if id == who { return (worker as i64)*STRIDE; }
    return id*STRIDE+FILE_AT;
}

fn in_range(ptr: u64, lo: u64, hi: u64) -> bool { return ptr >= lo && ptr < hi; }

fn thread_range_busy(p: const u8[:], frame: const u64[:], lo: u64, length: u64) -> bool {
    if lo < USER_BASE || lo >= USER_TOP || length == 0 || length > USER_TOP-lo { return false; }
    let hi = lo+((length+PAGE-1)/PAGE)*PAGE;
    for id in TASKS {
        if id != who && !member(id) { continue; }
        if id == who && leader_gone != 0 { continue; }
        let at = thread_at(id);
        let live = id == current_tid()-1;
        let sp = if live { frame[20] } else { elf64(p,at+REGS+160) };
        let pc = if live { frame[17] } else { elf64(p,at+REGS+136) };
        let fs = if live { app_get_fs() } else { elf64(p,at+8) };
        let tid = if live { clear_tid } else { elf64(p,at+16) };
        let robust = if live { robust_head } else { elf64(p,at+24) };
        if (sp > lo && sp <= hi) || in_range(pc,lo,hi) || in_range(fs,lo,hi) ||
           (tid < hi && tid+4 > lo) || (robust < hi && robust+24 > lo) ||
           (thread_top[id] > lo && thread_top[id] <= hi) ||
           in_range(waiting_word[id],lo,hi) || in_range(seq_ptr[id],lo,hi) ||
           (signal_sp[id] < hi && signal_sp[id]+440 > lo) { return true; }
    }
    return false;
}

fn switch_thread(p: u8[:], frame: u64[:], dest: i64, retiring: bool) {
    let save = thread_at(current_tid()-1);
    if !retiring { store_thread(p[save..save+FILE_AT],frame); }
    let load = thread_at(dest);
    worker_live = if dest == who { 0 } else { dest as u8 };
    let s = p[load..load+FILE_AT];
    app_set_fs(elf64(s,8));
    clear_tid = elf64(s,16);
    robust_head = elf64(s,24);
    blocked_bits = elf64(s,32);
    for k in 22 { frame[k] = elf64(s,REGS+k*8); }
    proc_select(s[FP_AT],physical(0));
}

fn free_lane(p: u8[:], slot: i64) {
    for j in 2*FILE_AT { p[slot*STRIDE+j] = 0; }
    for j in 704 { p[slot*STRIDE+PAIR_AT+32+j] = 0; }
    reset_local(slot);
    group_of[slot] = 0;
    thread_top[slot] = 0;
    pending_signals[slot] = 0;
    waiting_pid[slot] = 0;
    wake_tick[slot] = 0;
    waiting_word[slot] = 0;
    waiting_mask[slot] = 0;
}

fn release_thread(p: u8[:]) {
    if worker != 0 {
        for id in TASKS { if member(id) { free_lane(p,id); } }
    }
    waiting_pid[who] = 0;
    ready_at[who] = 0;
    wake_tick[who] = 0;
    waiting_word[who] = 0;
    waiting_mask[who] = 0;
    ap_cursor[who] = 0;
    worker_live = 0;
    leader_gone = 0;
    worker = 0;
}

fn wake_lanes(addr: u64, mask: u64, count: i64) -> i64 {
    var woken = 0;
    let now = pit_count();
    for id in TASKS {
        if woken >= count { break; }
        if (id == who || member(id)) && waiting_word[id] == addr &&
           (waiting_mask[id] & mask) != 0 {
            waiting_word[id] = 0;
            waiting_mask[id] = 0;
            if wake_tick[id] > now {
                let refund = wake_tick[id]-now;
                if refund <= sleep_charge { sleep_charge -= refund; }
            }
            wake_tick[id] = 0;
            woken += 1;
        }
    }
    return woken;
}

// Clear TID and notify a matching join before retiring the context. Never
// leave the last runnable thread parked behind an abandoned wait address.
fn leave_thread(buf: u8[:], p: u8[:], frame: u64[:]) -> bool {
    if worker == 0 { return false; }
    let old = current_tid()-1;
    if clear_tid != 0 {
        if !proc_word(buf,clear_tid,0) { proc_bad = true; }
        else if wake_lanes(clear_tid,0xffffffff,1) > 1 { proc_bad = true; }
    }
    var dest = next_lane(old);
    // A sleeping successor must keep its deadline, even if the last
    // runnable helper is exiting. rotate will select the next ready PID.
    if dest < 0 {
        for id in TASKS {
            if id != old && (id == who || member(id)) &&
               (wake_tick[id] != 0 || waiting_pid[id] != 0) { dest = id; break; }
        }
    }
    let interrupted = dest < 0;
    if interrupted {
        for id in TASKS {
            if (id == who || member(id)) && waiting_word[id] != 0 {
                dest = id;
                waiting_word[id] = 0;
                waiting_mask[id] = 0;
                break;
            }
        }
    }
    if dest < 0 { return false; }
    switch_thread(p,frame,dest,true);
    if interrupted { frame[14] = (-4) as u64; }
    if old == who {
        leader_gone = 1;
        reset_local(old);
        pending_signals[old] = 0;
    } else {
        if old == worker {
            worker = 0;
            for id in TASKS {
                if member(id) && id != old {
                    worker = id as u8;
                    // Keep the slot marker and parent fields intact.
                    for k in FILE_AT-8 { p[id*STRIDE+8+k] = p[old*STRIDE+8+k]; }
                    break;
                }
            }
        }
        free_lane(p,old);
    }
    return true;
}

// The AP is quiescent throughout compare-and-park. A futex key includes
// the address space, so identical virtual addresses in siblings never mix.
fn thread_futex(buf: const u8[:], addr: u64, flags: u64, value: u64, timeout: u64, bits: u64) -> i64 {
    let op = flags & ~384;
    if op != 0 && op != 1 && op != 9 && op != 10 { return -38; }
    if (flags & 256) != 0 && op != 9 { return -38; }
    let mask = if op >= 9 { bits & 0xffffffff } else { 0xffffffff as u64 };
    if addr%4 != 0 || mask == 0 { return -22; }
    if !user_span(buf,addr,4,false) { return -14; }
    if op == 1 || op == 10 {
        if (value & 0x80000000) != 0 { return -22; }
        return wake_lanes(addr,mask,(value & 0xffffffff) as i64);
    }
    if timeout != 0 && !user_span(buf,timeout,16,false) { return -14; }
    if (elf32(buf,copy_source(buf,addr as i64)) as u64) != (value & 0xffffffff) { return -11; }
    let me = current_tid()-1;
    if timeout != 0 {
        let clock = if (flags & 256) != 0 { 0 as u64 } else { 1 as u64 };
        let rc = sleep_request(buf,clock,if op == 9 { 1 as u64 } else { 0 as u64 },timeout);
        if rc != 0 { return rc; }
        if wake_tick[me] == 0 { return -110; }
    } else if next_lane(me) < 0 && first_alarm() == ~0 {
        return -35;
    }
    waiting_word[me] = addr;
    waiting_mask[me] = mask;
    return 0;
}

fn start_thread(buf: u8[:], p: u8[:], frame: const u64[:]) -> i64 {
    let flags = frame[9];
    let top = frame[10];
    let parent_tid = frame[11];
    let child_tid = frame[5];
    let tls = frame[7];
    // VM | FS | FILES | SIGHAND | THREAD. Accept SYSVSEM (no SysV
    // semaphore objects), SETTLS, PARENT_SETTID, CHILD_SETTID/CLEARTID.
    if (flags & 0x10f00) != 0x10f00 || (flags & ~0x13d0f00) != 0 || top%16 != 0 { return -22; }
    if top < PAGE || !user_span(buf,top-PAGE,PAGE,true) { return -14; }
    for id in TASKS {
        if member(id) && thread_top[id] > top-PAGE && thread_top[id]-PAGE < top { return -11; }
    }
    if (top > STACK_BASE as u64 && top-PAGE < STACK_END) ||
       (frame[20] >= top-PAGE && frame[20] <= top) { return -22; }
    let with_tls = (flags & 0x80000) != 0;
    let pt = (flags & 0x100000) != 0;
    let ct = (flags & 0x1200000) != 0;
    if (with_tls && !user_span(buf,tls,1,true)) ||
       (pt && !user_span(buf,parent_tid,4,true)) ||
       (ct && !user_span(buf,child_tid,4,true)) { return -14; }
    if (with_tls && tls >= top-PAGE && tls < top) ||
       (pt && (parent_tid%4 != 0 || (parent_tid >= top-PAGE && parent_tid < top))) ||
       (ct && (child_tid%4 != 0 || (child_tid >= top-PAGE && child_tid < top))) { return -22; }
    var slot = 1;
    while slot < pool_tasks && p[slot*STRIDE] != 0 { slot += 1; }
    if slot >= pool_tasks { return -11; }
    // Preflight all outputs before the first write. No other thread can
    // change these mappings before publication at the end of the syscall.
    if pt && !proc_word(buf,parent_tid,slot+1) { return -14; }
    if (flags & 0x1000000) != 0 && !proc_word(buf,child_tid,slot+1) { return -14; }
    let begin = slot*STRIDE+FILE_AT;
    let s = p[begin..begin+FILE_AT];
    store_thread(s,frame);
    if with_tls { put64(s,8,tls); }
    put64(s,16,if (flags & 0x200000) != 0 { child_tid } else { 0 });
    put64(s,24,0);
    put64(s,REGS+8*14,0);
    put64(s,REGS+8*20,top);
    reset_local(slot);
    pending_signals[slot] = 0;
    p[slot*STRIDE] = THREAD_SLOT;
    if worker == 0 { worker = slot as u8; }
    group_of[slot] = (who+1) as u8;
    thread_top[slot] = top;
    return slot+1;
}

fn proc_free(buf: u8[:], states: u8[:], s: u8[:], count: i64) {
    for i in count {
        let phys = elf64(s,PFN_AT+8*i) as i64;
        vm_alias(0,phys);
        vm_free(buf,states,0,phys);
    }
    vm_alias(0,vm_table);
    put64(s,16,0);
}

fn fork_process(buf: u8[:], states: u8[:], p: u8[:], frame: u64[:], flags: u64, tid: u64) -> i64 {
    if flags != 17 && flags != 0x1200011 { return -22; }
    if flags != 17 && !user_span(buf,tid,4,true) { return -14; }
    var id = 1;
    while id < TASKS && p[id*STRIDE] != 0 { id += 1; }
    if id == TASKS { return -11; }
    if id >= pool_tasks || 2*private_pages() > available_pages(p) { return -11; }
    let child = p[id*STRIDE..(id+1)*STRIDE];
    // Inherit both ceilings, but never the parent's consumed CPU time.
    save_task(child,frame);
    child[97] = 0;
    // Only the caller survives fork. The copied VM contains its TLS,
    // but no helper contexts or pending waits belong to the new PID.
    for i in 3 { child[PAIR_AT+i] = 0; }
    for i in nframes {
        let phys = take_page(states);
        if phys == 0 {
            proc_free(buf,states,child,i);
            for j in STRIDE { child[j] = 0; }
            return -11;
        }
        put64(child,PFN_AT+8*i,phys as u64);
    }
    for i in nframes {
        vm_alias(0,elf64(child,PFN_AT+8*i) as i64);
        proc_copy(buf[VM_PT],buf[i*PAGE]);
        if i == 0 || i == 1 {
            put64(buf,VM_PT,elf64(child,PFN_AT+8*(i+1)) | 7);
        } else if i == 2 {
            for k in pts.len {
                if pts[k] != 0 { put64(buf,VM_PT+8*k,elf64(child,PFN_AT+8*(pts[k] as i64)) | 7); }
            }
        } else if i < first_leaf {
            for k in 512 {
                let at = VM_PT+8*k;
                let leaf = elf64(buf,at);
                if leaf == 0 { continue; }
                let phys = (leaf & 0x000ffffffffff000) as i64;
                var j = first_leaf;
                while j < nframes && physical(j) != phys { j += 1; }
                if j == nframes {
                    vm_alias(0,0);
                    proc_free(buf,states,child,nframes);
                    for x in STRIDE { child[x] = 0; }
                    return -14;
                }
                put64(buf,at,(leaf & 0x8000000000000fff) | elf64(child,PFN_AT+8*j));
            }
        }
    }
    vm_alias(0,vm_table);
    if !clone_vm(buf,states,child) {
        proc_free(buf,states,child,nframes);
        for x in STRIDE { child[x] = 0; }
        return -11;
    }
    for fd in FD_CAP {
        if handles[fd].node != 0 { share_file(p,fd,id,false); }
    }
    put64(child,REGS+14*8,0);
    put64(child,56,tid);
    reset_actions(id,who);
    let caller = current_tid()-1;
    seq_ptr[id] = seq_ptr[caller];
    seq_sig[id] = seq_sig[caller];
    if signal_sp[caller] != 0 {
        signal_sp[id] = signal_sp[caller];
        for i in 704 { child[SIGNAL_AT+i] = p[caller*STRIDE+SIGNAL_AT+i]; }
    }
    inherit_exe(id,who);
    net_clone(p);
    child[2] = 1;
    child[1] = (who+1) as u8;
    child[0] = RUN;
    if !family { p[0] = RUN; }
    family = true;
    return id+1;
}

fn wait_child(buf: u8[:], p: u8[:], pid: u64, status: u64, options: u64) -> i64 {
    if options > 1 { return -22; }
    if status != 0 && !user_span(buf,status,4,true) { return -14; }
    var found = false;
    for i in TASKS {
        let at = i*STRIDE;
        if p[at] == 0 || p[at+1] != who+1 { continue; }
        if pid != 0xffffffff && pid != ~0 && pid != (i+1) as u64 { continue; }
        found = true;
        if p[at] == DEAD {
            if !proc_word(buf,status,elf64(p,at+8) as i64) { return -14; }
            for j in STRIDE { p[at+j] = 0; }
            return i+1;
        }
    }
    if !found { return -10; }
    if options == 1 { return 0; }
    if worker != 0 {
        waiting_pid[current_tid()-1] = if pid == 0xffffffff { -1 } else { pid as i64 };
    } else { p[who*STRIDE] = WAIT; }
    return 0;
}

// A timed sleeper retains its resources and is still a live peer. Unlike
// wait4, a timer never consumes a child status. Only rotate selects a PID.
extern fn pit_idle_until(at: u64);
var wake_tick: u64[TASKS];
var sleep_charge: u64;

fn sleep_request(buf: const u8[:], clock: u64, flags: u64, addr: u64) -> i64 {
    if clock > 1 || flags > 1 { return -22; }
    if !user_span(buf,addr,16,false) { return -14; }
    var ts: u8[16] = [0;16];
    for j in 16 { ts[j] = buf[copy_source(buf,(addr as i64)+j)]; }
    var seconds = elf64(ts,0);
    let nanos = elf64(ts,8);
    if (seconds as i64) < 0 || nanos >= 1000000000 { return -22; }
    let now = pit_count();
    var fraction = (nanos+9999999)/10000000;
    var partial: u64 = 1;
    if flags == 1 {
        var base = now/100;
        var sub = now%100;
        if clock == 0 {
            let rtc = rtc_seconds();
            if rtc < 0 { return -5; }
            base = rtc as u64;
            sub = 0;
        }
        if seconds < base || (seconds == base && fraction <= sub) { return 0; }
        seconds -= base;
        if fraction < sub { seconds -= 1; fraction += 100; }
        fraction -= sub;
        partial = 0;
    }
    if seconds == 0 && fraction == 0 { return 0; }
    // Budget the whole family, including the partial first PIT interval.
    // Neither exec nor fork grants more time. Bound before multiplication.
    let max_seconds = if console_boot { 60 as u64 } else { 1 as u64 };
    if seconds > max_seconds { return -11; }
    let ticks = seconds*100 + fraction + partial;
    if ticks+sleep_charge > max_seconds*100+1 { return -11; }
    if ticks >= ~now { return -75; }
    sleep_charge += ticks;
    if worker_live == 0 { wake_tick[who] = now+ticks; }
    else { wake_tick[current_tid()-1] = now+ticks; }
    return 0;
}

fn first_alarm() -> u64 {
    var first = ~0 as u64;
    for id in TASKS {
        if (id == who || member(id)) && wake_tick[id] != 0 && wake_tick[id] < first {
            first = wake_tick[id];
        }
    }
    return first;
}

// The BSP owns every saved context. Publish a timeout to RAX before
// allowing either CPU to pick up the thread, never to its successor.
fn expire_waits(p: u8[:], frame: u64[:]) {
    let now = pit_count();
    for id in TASKS {
        if (id != who && !member(id)) || wake_tick[id] == 0 || wake_tick[id] > now { continue; }
        wake_tick[id] = 0;
        if waiting_word[id] != 0 {
            waiting_word[id] = 0;
            waiting_mask[id] = 0;
            if id == current_tid()-1 { frame[14] = (-110) as u64; }
            else { put64(p,thread_at(id)+REGS+112,(-110) as u64); }
        }
    }
}

fn rotate(buf: u8[:], p: u8[:], frame: u64[:]) -> u32 {
    if !family || p[who*STRIDE] == RUN { expire_waits(p,frame); }
    if worker != 0 {
        let me = current_tid()-1;
        var dest = next_lane(me);
        // Preserve AP affinity across short BSP yields. Pull a thread back
        // for a pending syscall, a sleeping leader, or a uniprocessor boot.
        if me == who && runnable(who) && ap_available() != 0 {
            dest = -1;
            // Continue the BSP's round-robin order, independent of AP
            // dispatch. Preferring the last AP can indefinitely reselect
            // its sched_yield while earlier startup calls are queued.
            for j in TASKS-1 {
                let id = (me+1+j)%TASKS;
                if member(id) && runnable(id) && elf64(p,thread_at(id)+REGS+120) == 257 {
                    dest = id;
                    break;
                }
            }
        }
        if dest >= 0 { switch_thread(p,frame,dest,false); }
    }
    let here = who*STRIDE;
    if !family || p[here] == RUN {
        ready_at[who] = if runnable(current_tid()-1) { 0 } else { first_alarm() };
    }
    if !family {
        if ready_at[who] == ~0 { return terminate_fault(13,0); }
        if ready_at[who] != 0 {
            pit_idle_until(ready_at[who]);
            expire_waits(p,frame);
            let active = current_tid()-1;
            if !runnable(active) { switch_thread(p,frame,next_lane(active),false); }
        }
        return 0;
    }
    if p[here] == RUN || p[here] == WAIT { save_task(p[here..here+STRIDE],frame); }
    // A waiting parent can have resumed between forks. Start the children
    // that have not run before granting a sibling a second slice.
    var next = (who+1)%TASKS;
    if p[here] == WAIT {
        for j in TASKS {
            let id = (who+1+j)%TASKS;
            let k = id*STRIDE;
            if p[k] == RUN && p[k+1] == who+1 && p[k+2] != 0 {
                next = id;
                break;
            }
        }
    }
    var earliest = ~0 as u64;
    for j in TASKS {
        let id = (next+j)%TASKS;
        if p[id*STRIDE] == RUN && ready_at[id] < earliest { earliest = ready_at[id]; }
    }
    if earliest == ~0 { return terminate_fault(13,0); }
    if earliest != 0 { pit_idle_until(earliest); }
    let now = pit_count();
    for j in TASKS {
        let id = (next+j)%TASKS;
        let at = id*STRIDE;
        if p[at] != RUN || ready_at[id] > now { continue; }
        ready_at[id] = 0;
        who = id;
        select_vm(buf,p[at..at+STRIDE]);
        restore_task(p[at..at+STRIDE],frame);
        expire_waits(p,frame);
        let active = current_tid()-1;
        if !runnable(active) {
            let other = next_lane(active);
            if other < 0 { return terminate_fault(13,0); }
            switch_thread(p,frame,other,false);
        }
        if p[at+2] != 0 {
            p[at+2] = 0;
            if !proc_word(buf,clear_tid,id+1) { return terminate_fault(14,0); }
        }
        if p[at+3] != 0 {
            p[at+3] = 0;
            frame[14] = wait_child(buf,p,frame[9],frame[10],frame[11]) as u64;
        }
        return 0;
    }
    return terminate_fault(13,0);
}

fn child_end(buf: u8[:], states: u8[:], p: u8[:], frame: u64[:], status: i64) -> u32 {
    wake_tick[who] = 0;
    release_thread(p);
    reset_actions(who,-1);
    net_release(p);
    for fd in FD_CAP { share_file(p,fd,-1,true); }
    let at = who*STRIDE;
    let parent = (p[at+1] as i64)-1;
    let boss = parent*STRIDE;
    if clear_tid != 0 && user_span(buf,clear_tid,4,true) {
        if !proc_word(buf,clear_tid,0) { proc_bad = true; }
    }
    // clear_tid can point into a private mapping. Retire it before unmapping.
    if !vm_close(buf,states) { proc_bad = true; }
    for i in TASKS {
        if p[i*STRIDE+1] == who+1 {
            if root_retired {
                p[i*STRIDE+1] = 0;
                if p[i*STRIDE] == DEAD { for k in STRIDE { p[i*STRIDE+k] = 0; } }
            } else { p[i*STRIDE+1] = 1; }
        }
    }
    let child = p[at..at+STRIDE];
    save_task(child,frame);
    map_owned(0);
    proc_free(buf,states,child,nframes);
    for j in STRIDE { p[at+j] = 0; }
    // The kernel owns parentless processes and immediately reaps zombies.
    // Slot zero stays reserved, so a new fork cannot impersonate PID 1.
    if parent < 0 { return rotate(buf,p,frame); }
    p[at] = DEAD;
    p[at+1] = (parent+1) as u8;
    put64(p,at+8,status as u64);
    // A threaded waiter retains its wait4 arguments and retries once,
    // under the same mapping checks, after a matching child is published.
    for id in TASKS {
        if (id == parent || group_of[id] == parent+1) &&
           (waiting_pid[id] == -1 || waiting_pid[id] == who+1) {
            waiting_pid[id] = 0;
            ready_at[parent] = 0;
        }
    }
    if p[boss] == WAIT {
        let wanted = elf64(p,boss+REGS+9*8);
        if wanted == 0xffffffff || wanted == ~0 || wanted == (who+1) as u64 {
            p[boss] = RUN;
            p[boss+3] = 1;
        }
    }
    return rotate(buf,p,frame);
}

fn proc_finish(buf: u8[:], states: u8[:], p: u8[:]) -> bool {
    auth_job = false;
    release_thread(p);
    for j in TASKS {
        if group_of[j] != 0 { free_lane(p,j); }
        waiting_word[j] = 0;
        waiting_mask[j] = 0;
        ap_cursor[j] = 0;
        wake_tick[j] = 0;
        ready_at[j] = 0;
        waiting_pid[j] = 0;
        clear_exe(j);
        reset_actions(j,-1);
    }
    sleep_charge = 0;
    blocked_bits = 0;
    if !family {
        for i in 2*FD_CAP { p[KEY_AT+i] = 0; }
        for i in 2*STRIDE { p[(TASKS+1)*STRIDE+i] = 0; }
        return true;
    }
    // If the family budget expires in a child, reap the suspended parent too.
    for i in TASKS {
        if i == who { continue; }
        let s = p[i*STRIDE..(i+1)*STRIDE];
        if s[0] == RUN || s[0] == WAIT {
            free_saved_vm(buf,states,s);
            proc_free(buf,states,s,elf64(s,16) as i64);
        }
    }
    for i in p.len { p[i] = 0; }
    who = 0;
    root_retired = false;
    family = false;
    return !proc_bad;
}

extern fn proc_exec(root: i64);

// The private staging slot is never a PID. Copy the vectors before changing
// any mappings. The low 1 KiB of the argument area holds vectors and auxv.
// The stream console may pass a script in a separate, NUL-terminated argv
// element. Both pages already belong to the new private stack.
fn argument_size() -> i64 { return if stream_boot { 2*PAGE } else { PAGE }; }
fn exec_args(buf: const u8[:], staging: u8[:], argv: u64, env: u64) -> i64 {
    var end = 8;
    var dest = 1024;
    for which in 2 {
        let vec = if which == 0 { argv } else { env };
        if vec != 0 {
            for i in 17 {
                if vec >= USER_TOP || !user_span(buf,vec+(8*i as u64),8,false) { return -14; }
                var bytes: u8[8] = [0; 8];
                for k in 8 { bytes[k] = buf[copy_source(buf,(vec as i64)+8*i+k)]; }
                let ptr = elf64(bytes,0);
                if ptr == 0 { break; }
                if i == 16 { return -7; }
                if ptr >= USER_TOP { return -14; }
                put64(staging,end,dest as u64);
                end += 8;
                var j = 0;
                while true {
                    if dest >= argument_size()-1024 { return -7; }
                    let src = copy_source(buf,(ptr as i64)+j);
                    if src < 0 { return -14; }
                    staging[dest] = buf[src];
                    dest += 1;
                    if buf[src] == 0 { break; }
                    j += 1;
                }
            }
        }
        if which == 0 { put64(staging,0,((end-8)/8) as u64); }
        put64(staging,end,0);
        end += 8;
    }
    return end;
}

fn replace_image(buf: u8[:], states: u8[:], p: u8[:], frame: u64[:],
                 path: u64, argv: u64, env: u64) -> i64 {
    let staged = frame[14] == EXEC_BUFFER;
    let count = if staged { 0 } else { read_path(buf,path) };
    if count < 0 { return count; }
    if !disk_boot && fs_count == 0 { return -2; }
    if media_only { return -13; }
    if ram_boot && !tmp_reserve(buf,states) { return -12; }
    let volume = if ram_boot { buf[TMP_AT..TMP_AT+TMP_PAGES*PAGE] } else { p[DISK_AT..p.len] };
    if disk_boot && !disk_mount(volume) { return -5; }
    let storage_ro = if disk_boot { volume } else { buf[fs_start..fs_start+fs_size] };

    let id = if staged { 1 } else { resolve_path(storage_ro,0xffffff9c,count) };
    if id < 0 { return id; }
    var n = nodes[id];
    if staged {
        let rc = stage_program(buf,states,path,frame[5]);
        if rc != 0 { return rc; }
        n.size = frame[5] as i64;
    } else if disk_boot {
        if n.kind != 1 || !allowed(storage_ro,id,1) { return -13; }
    } else if n.kind != 5 { return -13; }
    if packed {
        let error = stage_extent(buf,states,storage_ro,id);
        if error != 0 { return error; }
    }
    let file = if packed || staged { buf[TMP_AT..TMP_AT+n.size] } else { storage_ro[n.offset..n.offset+n.size] };
    let data = p[TASKS*STRIDE..(TASKS+1)*STRIDE];
    let aux = exec_args(buf,data,argv,env);
    if aux < 0 { return aux; }
    let s = p[who*STRIDE..(who+1)*STRIDE];
    save_task(s,frame);
    let headroom = available_pages(p)-private_pages();
    // Every failure below restores the original ABI as well as the mapping.
    win_image = frame[14] == EXEC_WIN;
    let reason = if file.len > MAX_FILE { 33 } else { prepare_image(file,buf) };
    var seeds: u64[2] = [0; 2];
    var layout: u8[2] = [0;2];
    if reason == 51 || (reason == 0 && !random_pair(seeds)) {
        restore_task(s,frame);
        return -11;
    }
    if reason != 0 {
        restore_task(s,frame);
        return -8;
    }
    let next = count_tables();
    if !plan_layout(layout) {
        clear_pair(seeds[0]);
        restore_task(s,frame);
        return -11;
    }
    if nframes > INITIAL_FRAMES || nframes > page_cap || nframes > headroom {
        clear_pair(seeds[0]);
        restore_task(s,frame);
        return -12;
    }
    var launch: u64[5] = [0; 5];
    launch[3] = elf64(buf,2*PAGE) & ~4095;
    for i in nframes {
        set_pfn(i,(take_page(states)/PAGE) as u32);
        if physical(i) == 0 {
            clear_pair(seeds[0]);
            for j in i { if !give_page(states,physical(j)) { proc_bad = true; } }
            restore_task(s,frame);
            return -12;
        }
    }
    // All fallible validation and allocation finished. Discard the old
    // image only once its replacement is fully materialized.
    remember_exe(storage_ro,if staged { 0 } else { id });
    let pending = pending_signals[current_tid()-1];
    release_thread(p);
    pending_signals[who] = pending;
    for i in 704 { s[SIGNAL_AT+i] = 0; }
    if !vm_close(buf,states) { proc_bad = true; }
    map_owned(nframes);
    use_layout(layout[0],layout[1]);
    let arg_bytes = argument_size();
    // Staged strings held offsets until the new stack was committed.
    for i in aux/8-1 {
        let at = 8+8*i;
        let offset = elf64(data,at);
        if offset != 0 { put64(data,at,STACK_END-(arg_bytes as u64)+offset); }
    }
    construct(file,buf,next,launch,seeds);
    clear_pair(seeds[0]);
    if !win_image {
        let stack = buf[nframes*PAGE-arg_bytes..nframes*PAGE];
        // Only ELF has a startup vector. Leave the PE stack zeroed.
        let source = arg_bytes-PAGE+startup_aux;
        let aux_size = if pie { 272 } else { 240 };
        for i in aux_size { data[aux+i] = stack[source+i]; }
        let name_at = arg_bytes-1024;
        for i in name_at { stack[i] = data[i]; }
        for i in 256 { stack[name_at+i] = 0; }
        for i in n.width { stack[name_at+i] = storage_ro[n.label+i]; }
        put64(stack,aux+216,STACK_END-1024);
    }
    for i in 22 { frame[i] = 0; }
    frame[17] = launch[1];
    frame[18] = 0x23;
    frame[19] = 0x202;
    frame[20] = if win_image { launch[2] } else { STACK_END-(arg_bytes as u64) };
    frame[21] = 0x1b;
    first_leaf = next;
    clear_tid = 0;
    robust_head = 0;
    reset_local(who);
    var zero_action: u8[32] = [0;32];
    for j in 64 {
        if action_handler(who*64+j) > 1 { store_action(who*64+j,zero_action); }
    }
    for i in FD_CAP {
        if handles[i].cloexec && is_socket(i as u64) { detach(p,handles[i].pos); }
        if handles[i].cloexec { share_file(p,i,-1,true); }
        if handles[i].cloexec { handles[i] = Handle { .. }; }
    }
    app_set_fs(0);
    proc_exec(physical(0));
    proc_free(buf,states,s,elf64(s,16) as i64);
    return 0;
}
