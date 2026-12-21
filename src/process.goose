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
// A zombie occupies a PID but owns no frames. Single CPU, no switches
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

fn save_task(s: u8[:], frame: const u64[:]) {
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
    s[97] = spent as u8;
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
    p[who*STRIDE] = WAIT;
    return 0;
}

// A timed sleeper retains its resources and is still a live peer. Unlike
// wait4, a timer never consumes a child status. Only rotate selects a PID.
extern fn pit_idle_until(at: u64);
var wake_tick: u64[TASKS];
var sleep_charge: u64;

fn sleep_request(buf: const u8[:], clock: u64, flags: u64, addr: u64) -> i64 {
    if clock > 1 || flags != 0 { return -22; }
    if !user_span(buf,addr,16,false) { return -14; }
    var ts: u8[16] = [0;16];
    for j in 16 { ts[j] = buf[copy_source(buf,(addr as i64)+j)]; }
    let seconds = elf64(ts,0);
    let nanos = elf64(ts,8);
    if (seconds as i64) < 0 || nanos >= 1000000000 { return -22; }
    if seconds == 0 && nanos == 0 { return 0; }
    // Budget the whole family, including the partial first PIT interval.
    // Neither exec nor fork grants more time. Bound before multiplication.
    let max_seconds = if console_boot { 60 as u64 } else { 1 as u64 };
    if seconds > max_seconds { return -11; }
    let ticks = seconds*100 + (nanos+9999999)/10000000 + 1;
    if ticks+sleep_charge > max_seconds*100+1 { return -11; }
    let now = pit_count();
    if ticks >= ~now { return -75; }
    sleep_charge += ticks;
    wake_tick[who] = now+ticks;
    return 0;
}

fn rotate(buf: u8[:], p: u8[:], frame: u64[:]) -> u32 {
    if !family {
        if wake_tick[who] != 0 { pit_idle_until(wake_tick[who]); wake_tick[who] = 0; }
        return 0;
    }
    let here = who*STRIDE;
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
        if p[id*STRIDE] == RUN && wake_tick[id] < earliest { earliest = wake_tick[id]; }
    }
    if earliest == ~0 { return terminate_fault(13,0); }
    if earliest != 0 { pit_idle_until(earliest); }
    let now = pit_count();
    for j in TASKS {
        let id = (next+j)%TASKS;
        let at = id*STRIDE;
        if p[at] != RUN || wake_tick[id] > now { continue; }
        wake_tick[id] = 0;
        who = id;
        select_vm(buf,p[at..at+STRIDE]);
        restore_task(p[at..at+STRIDE],frame);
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
    for j in TASKS { wake_tick[j] = 0; }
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
