import src.disk;
import src.stream;
import src.serial;
import src.windows;

// The supervisor window exists only in the host root. Page indices in it
// are private to this run. No file, stack or syscall input supplies a PFN.
extern fn app_window(frames: const u32&, count: i64, b: const u32&, c: const u32&, d: const u32&, e: const u32&);
extern fn module_window(first: i64, last: i64);
extern fn app_seed() -> u64;
extern fn clear_sample(at: u8&);
extern fn clear_pair(at: u64&);

// Publish only complete pairs. Neither a short read nor a clock value
// may substitute for the generator when creating a new address space.
fn random_pair(words: u64[:]) -> bool {
    let first = app_seed();
    let second = app_seed();
    if first == 0 || second == 0 || first == second { return false; }
    words[0] = first;
    words[1] = second;
    return true;
}

extern fn app_slide() -> i64;

// The last directory entry also holds the optional PHDR copy at its
// low end. At every slide the stack keeps a guard on either side.
// Use independent words, never the bytes exported through AT_RANDOM.
fn plan_layout(layout: u8[:]) -> bool {
    let debug = app_slide() == 0;
    if debug && !pie { return true; }
    var draws: u64[2] = [0;2];
    if !random_pair(draws) { return false; }
    if !debug { layout[0] = (draws[0] & 255) as u8; }
    for step in 128 {
        let slot = ((draws[1] & 127) as i64 + step) % 128;
        var free = true;
        for g in VM_GROUPS {
            if pts[256+slot+g] != 0 { free = false; break; }
        }
        if free { layout[1] = slot as u8; clear_pair(draws[0]); return true; }
    }
    clear_pair(draws[0]);
    return false;
}

// Some dynamic console tools put 256 KiB of I/O buffers on the stack.
// Charge the extra pages to the existing task and family limits.
// In PD slot 511, 1 guard + 255 slide + 80 stack + 1 guard < 511.
fn console_extra_pages() -> i64 {
    return if console_boot && pie { 64 } else { 0 };
}

fn use_layout(gap: u8, slot: u8) {
    STACK_END = (USER_TOP-PAGE-(gap as i64)*PAGE) as u64;
    STACK_BASE = (STACK_END as i64)-(STACK_PAGES+console_extra_pages())*PAGE;
    VM_DIR = 256+(slot as i64);
    VM_BASE = VM_DIR << 21;
}

var program_name: u8[64];
var clear_tid: u64;
var robust_head: u64;
// Store page numbers (at most 28 bits), never truncated byte addresses.
// A Goose global initializer must fit in the 4096-byte native value
// limit. Pass independent banks to the mapper, never assume adjacency.
var owned: u32[1024];
var bank_b: u32[1024];
var bank_c: u32[1024];
var bank_d: u32[1024];
var bank_e: u32[MAX_FRAMES-4096];
fn physical(index: i64) -> i64 {
    if index < 1024 { return (owned[index] as i64)*PAGE; }
    if index < 2048 { return (bank_b[index-1024] as i64)*PAGE; }
    if index < 3072 { return (bank_c[index-2048] as i64)*PAGE; }
    if index < 4096 { return (bank_d[index-3072] as i64)*PAGE; }
    return (bank_e[index-4096] as i64)*PAGE;
}
fn set_pfn(index: i64, value: u32) {
    if index < 1024 { owned[index] = value; }
    else if index < 2048 { bank_b[index-1024] = value; }
    else if index < 3072 { bank_c[index-2048] = value; }
    else if index < 4096 { bank_d[index-3072] = value; }
    else { bank_e[index-4096] = value; }
}
fn map_owned(count: i64) {
    app_window(owned[0], count, bank_b[0], bank_c[0], bank_d[0], bank_e[0]);
}
var nframes: i64;
// The user PD covers 1 GiB. Each nonzero index identifies an owned PT.
var pts: u8[512];
var app_live: bool;
var app_status: i64;
var app_fault: i64;
var app_error: u64;
var first_leaf: i64;
var option42: bool;
var console_boot: bool;
var live_cd: bool;
var module_list: i64;
var module_total: i64;
var net_port: i64;
extern fn nic_stop() -> i64;
var module_index: i64;

fn decimal(number: i64) {
    var place = 100000;
    while place > 1 && place > number { place /= 10; }
    while place > 0 {
        serial_write(('0' + (number / place) % 10) as u8);
        place /= 10;
    }
}

// Physical frames for each private address space. The separate ceilings
// for image, brk and mmap still apply. The host workspace is shared.
let PAGE_CEILING = MAX_FRAMES+4096+16;
let TICK_CEILING = 100;
let TASKS = 16;
let POOL_MAX = TASKS*PAGE_CEILING+INITIAL_FRAMES;
var pool_pages: i64;
var pool_tasks: i64;

// Immutable per launch. Unlike private quotas, this includes sleeping
// siblings and the replacement image while the old image is still live.
fn pool_options(low: const u8[:], start: i64) -> i64 {
    let prefix = " pool ";
    for j in prefix.len { if low[start+j] != prefix[j] { return -1; } }
    var pos = start+prefix.len;
    for j in 3 {
        var value = 0;
        let max = if j == 0 { POOL_MAX } else { if j == 1 { TASKS } else { FD_CAP } };
        while low[pos] != 0 && low[pos] != ' ' {
            let digit = low[pos];
            if digit < '0' || digit > '9' { return -1; }
            value = value*10+digit-'0';
            if value > max { return -1; }
            pos += 1;
        }
        if value == 0 || (j == 2 && value < 3) { return -1; }
        if j == 0 { pool_pages = value; }
        if j == 1 { pool_tasks = value; }
        if j == 2 { fd_ceiling = value; return pos; }
        if low[pos] != ' ' { return -1; }
        pos += 1;
    }
    return -1;
}

var boot_pages: i64;
var boot_ticks: u64;
var page_cap: i64;
var tick_cap: u64;
var spent: u64;
var accounted: u64;
var command_start: u64;

// Parse two positive decimal values, leaving the next option separator.
fn quota_options(low: const u8[:], start: i64) -> i64 {
    let prefix = " quota ";
    for j in prefix.len { if low[start+j] != prefix[j] { return -1; } }
    var pos = start+prefix.len;
    for j in 2 {
        var value = 0;
        let cap = if j == 0 { PAGE_CEILING } else { TICK_CEILING };
        while low[pos] != 0 && low[pos] != ' ' {
            let ch = low[pos];
            if ch < '0' || ch > '9' { return -1; }
            value = 10*value + ch-'0';
            if value > cap { return -1; }
            pos += 1;
        }
        if value == 0 { return -1; }
        if j == 0 {
            if low[pos] != ' ' { return -1; }
            boot_pages = value;
            pos += 1;
        } else { boot_ticks = value as u64; }
    }
    return pos;
}

// One trusted UID/GID pair per executable, independent of the volume
// module. A single pair applies to both executables in a two-item queue.
var launch_uid: i64[2];
var launch_gid: i64[2];

fn user_options(low: const u8[:], start: i64, slot: i64) -> i64 {
    let prefix = " user ";
    for j in prefix.len { if low[start+j] != prefix[j] { return -1; } }
    var pos = start+prefix.len;
    for j in 2 {
        var id = 0;
        while low[pos] != 0 && low[pos] != ' ' {
            let ch = low[pos];
            if ch < '0' || ch > '9' { return -1; }
            id = 10*id + ch-'0';
            if id > 65534 { return -1; }
            pos += 1;
        }
        if id == 0 { return -1; }
        if j == 0 {
            if low[pos] != ' ' { return -1; }
            launch_uid[slot] = id;
            pos += 1;
        } else { launch_gid[slot] = id; }
    }
    return pos;
}

// map_pages has already checked the bounds of the command line and modules.
fn app_options(low: const u8[:], info: i64) -> bool {
    let flags = word32(low, info);
    if (flags & 4) == 0 { return true; }
    var cmd = word32(low, info+16) - LOW_START;
    while low[cmd] != 0 && low[cmd] != ' ' { cmd += 1; }
    if low[cmd] == 0 { return true; }
    cmd += 1;
    let key = "avis-run";
    for i in key.len { if low[cmd+i] != key[i] { return true; } }
    cmd += key.len;
    boot_pages = PAGE_CEILING;
    boot_ticks = TICK_CEILING;
    if low[cmd] == ' ' && low[cmd+1] == 'q' {
        cmd = quota_options(low,cmd);
        if cmd < 0 { return false; }
    }
    pool_pages = POOL_MAX;
    pool_tasks = TASKS;
    fd_ceiling = FD_CAP;
    if low[cmd] == ' ' && low[cmd+1] == 'p' {
        cmd = pool_options(low,cmd);
        if cmd < 0 { return false; }
    }
    launch_uid[0] = 1000;
    launch_gid[0] = 1000;
    var users = 0;
    while low[cmd] == ' ' && low[cmd+1] == 'u' {
        if users == 2 { return false; }
        cmd = user_options(low,cmd,users);
        if cmd < 0 { return false; }
        users += 1;
    }
    if users < 2 {
        launch_uid[1] = launch_uid[0];
        launch_gid[1] = launch_gid[0];
    }
    if low[cmd] == 32 && low[cmd+1] == 119 {
        let mode = " win";
        for j in mode.len { if low[cmd+j] != mode[j] { return false; } }
        cmd += mode.len;
        if low[cmd] != 0 { return false; }
        win_image = true;
    }
    if low[cmd] == ' ' && low[cmd+1] == 'c' {
        let mode = " console";
        for j in mode.len { if low[cmd+j] != mode[j] { return false; } }
        cmd += mode.len;
        console_boot = true;
        if low[cmd] == ' ' && low[cmd+1] == 's' {
            let profile = " stream fs ";
            for j in profile.len { if low[cmd+j] != profile[j] { return false; } }
            stream_boot = true;
            cmd += 7;
        }
        if low[cmd] == ' ' && low[cmd+1] == 'l' {
            let profile = " live";
            for j in profile.len { if low[cmd+j] != profile[j] { return false; } }
            cmd += profile.len;
            if low[cmd] != 0 { return false; }
            live_cd = true;
            fs_arg[0] = '@';
        }
        if low[cmd] == 0 {
            disk_boot = true;
            ram_boot = true;
        } else if low[cmd] != ' ' || (low[cmd+1] != 'd' && low[cmd+1] != 'f') { return false; }
    }
    // Only the boot command can opt a volume into this data-only profile.
    if low[cmd] == ' ' && low[cmd+1] == 'm' {
        let media = " media";
        for j in media.len { if low[cmd+j] != media[j] { return false; } }
        cmd += media.len;
        media_only = true;
    }
    if low[cmd] == ' ' && low[cmd+1] == 'f' && low[cmd+2] == 's' && low[cmd+3] == ' ' {
        fs_boot = true;
        cmd += 4;
        var j = 0;
        while low[cmd+j] != 0 {
            if j >= PATH_CAP { return false; }
            fs_arg[j] = low[cmd+j];
            j += 1;
        }
    } else if low[cmd] == ' ' && low[cmd+1] == 'n' {
        let key_net = " net ";
        for i in key_net.len { if low[cmd+i] != key_net[i] { return false; } }
        cmd += key_net.len;
        var k = 0;
        while low[cmd+k] != 0 {
            let ch = low[cmd+k];
            if k >= 5 || ch < '0' || ch > '9' { return false; }
            fs_arg[k] = ch;
            net_port = 10*net_port+ch-'0';
            k += 1;
        }
        if net_port < 1024 || net_port > 65535 { return false; }
    } else if low[cmd] == ' ' && low[cmd+1] == 't' {
        let tmp = " tmp";
        for j in tmp.len { if low[cmd+j] != tmp[j] { return false; } }
        cmd += tmp.len;
        if low[cmd] != 0 {
            if low[cmd] != ' ' { return false; }
            cmd += 1;
            var j = 0;
            while low[cmd+j] != 0 {
                if j >= tmp_arg.len-1 { return false; }
                if low[cmd+j] == ' ' {
                    if j == 0 || tmp_arg[j-1] == 0 || low[cmd+j+1] == 0 { return false; }
                } else {
                    if j == 0 || tmp_arg[j-1] == 0 { tmp_count += 1; }
                    if tmp_count > 14 { return false; }
                    tmp_arg[j] = low[cmd+j];
                }
                j += 1;
            }
            if j == 0 { return false; }
        }
        let name = "image";
        for j in name.len { fs_arg[j] = name[j]; }
        fs_boot = true;
        disk_boot = true;
        ram_boot = true;
    } else if low[cmd] == ' ' && low[cmd+1] == 'd' && low[cmd+2] == 'y' {
        let key_dyn = " dyn";
        for j in key_dyn.len { if low[cmd+j] != key_dyn[j] { return false; } }
        cmd += key_dyn.len;
        if low[cmd] != 0 {
            if low[cmd] != ' ' || low[cmd+1] != '4' || low[cmd+2] != '2' || low[cmd+3] != 0 { return false; }
            option42 = true;
        }
        dyn_boot = true;
        fs_boot = true;
    } else if low[cmd] == ' ' && low[cmd+1] == 'd' {
        let disk = " disk";
        for j in disk.len { if low[cmd+j] != disk[j] { return false; } }
        cmd += disk.len;
        if low[cmd] != 0 {
            let read = " read";
            for j in read.len { if low[cmd+j] != read[j] { return false; } }
            if low[cmd+read.len] != 0 { return false; }
            disk_read = true;
        }
        disk_boot = true;
        fs_arg[0] = '.';
    } else if low[cmd] != 0 {
        if low[cmd] != ' ' || low[cmd+1] != '4' || low[cmd+2] != '2' || low[cmd+3] != 0 { return false; }
        option42 = true;
    }
    if console_boot && (dyn_boot || disk_read) { return false; }
    if media_only && (dyn_boot || ram_boot || (!fs_boot && !disk_boot)) { return false; }
    if (flags & 8) == 0 { return false; }
    module_total = word32(low, info+20);
    module_list = word32(low, info+24);
    if win_image && module_total != 1 { return false; }
    // The stream volume includes its bootstrap shell. No later Multiboot
    // module can replace the read-only mapping while that shell is alive.
    if stream_boot { return module_total == 1 && users < 2 && fs_boot; }
    if console_boot && module_total != (if fs_boot { 2 } else { 1 }) { return false; }
    if users == 2 && module_total != (if fs_boot { 3 } else { 2 }) { return false; }
    if fs_boot { return module_total >= 2 && module_total <= 3; }
    return module_total > 0 && module_total <= 2;
}

fn put64(buf: u8[:], at: i64, value: u64) {
    for i in 8 { buf[at+i] = (value >> (8*i)) as u8; }
}

fn count_tables() -> i64 {
    for i in pts.len { pts[i] = 0; }
    // One PML4, one PDPT, one PD. PD[0] points to kernel_pt.
    var count = 3;
    var leaves = STACK_PAGES+console_extra_pages();
    if phdr_va == 0 { leaves += 1; }
    pts[511] = count as u8;
    count += 1;
    for i in load_count {
        for j in loads[i].pages {
            let dir = (loads[i].base + j*PAGE) >> 21;
            if pts[dir] == 0 { pts[dir] = count as u8; count += 1; }
            leaves += 1;
        }
    }
    // Reserve a PT if the possible heap crosses a directory boundary.
    // Data pages themselves are acquired on demand.
    var at = heap_base;
    while at < LOAD_END && at < heap_base + HEAP_PAGES*PAGE {
        let dir = at >> 21;
        if pts[dir] == 0 { pts[dir] = count as u8; count += 1; }
        at = (dir + 1) << 21;
    }
    nframes = count + leaves;
    return count;
}

fn install(buf: u8[:], va: i64, index: i64, flags: i64) {
    let offset = (pts[va >> 21] as i64) * PAGE + ((va / PAGE) & 511) * 8;
    var pte = (physical(index) as u64) | 5;
    if (flags & 2) != 0 { pte |= 2; }
    if (flags & 1) == 0 { pte |= (1 as u64) << 63; }
    put64(buf, offset, pte);
}

// argc, argv[], NULL, envp terminator, then ELF auxiliary pairs. The
// empty words and string terminators are in a freshly cleared page.
var startup_aux: i64;
fn startup(stack: u8[:], seeds: const u64[:]) -> u64 {
    for i in program_name.len { stack[PAGE-80+i] = program_name[i]; }
    put64(stack, PAGE-96, seeds[0]);
    put64(stack, PAGE-88, seeds[1]);
    let pass_path = (fs_boot && !dyn_boot) || disk_boot || net_port != 0;
    let at = if ram_boot { PAGE-1904 } else { if pass_path { PAGE-1520 } else { PAGE-400 } };
    put64(stack, at, if disk_read || net_port != 0 { 3 } else { if option42 || pass_path { 2 } else { 1 } });
    put64(stack, at+8, STACK_END-80);
    var aux = at+32;
    if pass_path {
        for j in fs_arg.len { stack[PAGE-1152+j] = fs_arg[j]; }
        put64(stack, at+16, STACK_END-1152);
        aux += 8;
        if ram_boot {
            put64(stack,at,(2+tmp_count) as u64);
            var index = 0;
            for j in tmp_arg.len {
                stack[PAGE-1328+j] = tmp_arg[j];
                if tmp_arg[j] != 0 && (j == 0 || tmp_arg[j-1] == 0) {
                    put64(stack,at+24+8*index,STACK_END-1328+(j as u64));
                    index += 1;
                }
            }
            aux += 8*tmp_count;
        } else if disk_read || net_port != 0 {
            let r = if disk_read { "read" } else { "guest" };
            for j in r.len { stack[PAGE-8+j] = r[j]; }
            put64(stack,at+24,STACK_END-8);
            aux += 8;
        }
    } else if option42 {
        stack[PAGE-8] = '4';
        stack[PAGE-7] = '2';
        put64(stack, at+16, STACK_END-8);
        aux += 8;
    }
    startup_aux = aux;
    put64(stack, aux, 6);     put64(stack, aux+8, PAGE);
    put64(stack, aux+16, 9); put64(stack, aux+24, image_pc);
    put64(stack, aux+32, 3); put64(stack, aux+40, phdr_va as u64);
    put64(stack, aux+48, 5); put64(stack, aux+56, phnum as u64);
    put64(stack, aux+64, 4); put64(stack, aux+72, 56);
    put64(stack, aux+80, 25); put64(stack, aux+88, STACK_END-96);
    put64(stack, aux+96, 16); put64(stack, aux+104, 0x07000001);
    for i in 4 {
        put64(stack, aux+112+16*i, (11+i) as u64);
        let identity = if i < 2 { task_uid } else { task_gid };
        put64(stack, aux+120+16*i, identity as u64);
    }
    put64(stack, aux+176, 23); put64(stack, aux+184, 0);
    put64(stack, aux+192, 17); put64(stack, aux+200, 100);
    put64(stack, aux+208, 31); put64(stack, aux+216, STACK_END-80);
    put64(stack, aux+224, 0); put64(stack, aux+232, 0);
    if pie {
        put64(stack,aux+224,7); put64(stack,aux+232,LD_BASE);
        put64(stack,aux+240,8); put64(stack,aux+248,0);
        put64(stack,aux+256,0); put64(stack,aux+264,0);
    }
    return STACK_END - PAGE + (at as u64);
}

fn construct(file: const u8[:], buf: u8[:], next: i64, launch: u64[:], seeds: const u64[:]) {
    for i in nframes { vm_wipe(buf,i*PAGE); }
    put64(buf, 0, (physical(1) as u64) | 7);
    put64(buf, PAGE, (physical(2) as u64) | 7);
    put64(buf, 2*PAGE, launch[3] | 3);
    for d in pts.len {
        if pts[d] != 0 { put64(buf, 2*PAGE + 8*d, (physical(pts[d]) as u64) | 7); }
    }
    var index = next;
    for i in load_count {
        let s = loads[i];
        let dest = index*PAGE + s.va - s.base;
        if pie && i >= ld_index {
            for j in s.size { buf[dest+j] = buf[ld_src+s.offset+j]; }
        } else {
            // Both ranges were checked by the loader. Copy only whole pages
            // inside p_filesz. Never read into a neighbouring segment.
            let full = s.size/PAGE;
            for j in full { proc_copy(buf[dest+j*PAGE],file[s.offset+j*PAGE]); }
            for j in s.size%PAGE { buf[dest+full*PAGE+j] = file[s.offset+full*PAGE+j]; }
        }
        if win_image { win_fixup(buf,dest,s); }
        for j in s.pages { install(buf, s.base+j*PAGE, index+j, s.flags); }
        index += s.pages;
    }
    if phdr_va == 0 {
        // The table need not be covered by a PT_LOAD. Give it a private R/NX page.
        for j in phnum*56 { buf[index*PAGE+j] = file[phoff+j]; }
        phdr_va = HEADER_PAGE;
        install(buf, HEADER_PAGE, index, 4);
        index += 1;
    }
    for j in STACK_PAGES+console_extra_pages() { install(buf, STACK_BASE+j*PAGE, index+j, 6); }
    index += STACK_PAGES-1;
    index += console_extra_pages();
    launch[4] = ((module_index-1) % 2) as u64;
    launch[0] = physical(0) as u64;
    if win_image {
        launch[1] = WIN_SHIM;
        launch[2] = STACK_END-64;
        return;
    }
    launch[1] = if pie && LD_BASE != 0 { ld_pc } else { image_pc };
    launch[2] = startup(buf[index*PAGE..(index+1)*PAGE], seeds);
}

fn reject_image(reason: i64) -> u32 {
    if fs_boot && module_index == 1 { module_index = module_total; }
    if win_image { report("PE REJECT "); }
    else { report("ELF REJECT "); }
    decimal(reason);
    if reason == 7 { report(" ET_DYN desteklenmiyor, dinamik yükleyici desteklenmiyor"); }
    if reason == 46 { report(" ENOENT"); }
    if reason == 47 { report(" EACCES"); }
    if reason == 48 { report(" ENOEXEC"); }
    if reason == 49 { report(" ENAMETOOLONG"); }
    if reason == 50 { report(" ENOMEM"); }
    if reason == 51 { report(" EAGAIN"); }
    if reason == 8 { report(" ET_REL desteklenmiyor"); }
    if reason == 16 { report(" dinamik yükleyici desteklenmiyor"); }
    serial_write(10);
    return 2;
}

// 0 end of queue, 1 ready, 2 rejected, any other status is a kernel error.
export fn avis_load(low: const u8[:], states: u8[:], buf: u8[:], launch: u64[:], window: const u8[:]) -> u32 {
    if clear_tid != 0 || robust_head != 0 { return 0xe605; }
    if module_index >= module_total {
        if fs_count > 0 {
            if stream_boot { module_window(0,0); } else { fs_window(0); }
            fs_count = 0;
        }
        return 0;
    }
    let mod = module_list + module_index*16;
    module_index += 1;
    let first = word32(low, mod);
    let last = word32(low, mod+4);
    if (!fs_boot && last > 0x2400000 || first >= last) || last > 0x2800000 || !module_ram[module_index-1] { return reject_image(44); }
    if last-first > MAX_FILE && !(fs_boot && module_index == 1) { return reject_image(33); }
    if ram_boot && module_index == 1 && last-first > PACKAGE_MAX { return reject_image(33); }
    let offset = first % PAGE;
    let limit = if stream_boot { MAX_FILE } else if fs_boot && module_index == 1 { DYN_CAP } else { window.len };
    if offset + last-first > limit { return reject_image(44); }
    // The Multiboot command string was checked by map_pages. Use its
    // basename only for argv[0], never to choose a loader or syscall path.
    for i in program_name.len { program_name[i] = 0; }
    let cmd = word32(low, mod+8);
    if cmd != 0 {
        var begin = cmd - LOW_START;
        var end = begin;
        while low[end] != 0 && low[end] != ' ' {
            if low[end] == '/' { begin = end+1; }
            end += 1;
        }
        if end-begin >= program_name.len { return reject_image(45); }
        for j in end-begin { program_name[j] = low[begin+j]; }
    }
    module_window(first, last);
    var result: u32 = 2;
    if fs_boot && module_index == 1 {
        if !ram_boot && !mount_ro(window[offset..offset+last-first]) {
            if !dyn_boot && last-first > FS_CAP { result = reject_image(33); }
            else { report("AVFS REJECT\n"); }
            module_index = module_total;
        } else {
            if stream_boot {
                // Host buffer starts at 2 MiB, module_window at 288 MiB.
                // The module is read-only and NX, mapped only in the host CR3.
                let volume = window[offset..offset+last-first];
                let id = lookup(volume,0,"avis-sh",fs_count);
                if id < 0 || nodes[id].kind != 5 {
                    module_window(0,0);
                    fs_count = 0;
                    return reject_image(44);
                }
                fs_start = 143*0x200000+offset;
                fs_size = last-first;
                let shell = nodes[id];
                return load_module(volume[shell.offset..shell.offset+shell.size],states,buf,launch);
            }
            if ram_boot { fs_count = 1; }
            fs_start = 152*0x200000+offset;
            fs_size = last-first;
            fs_window(1);
        }
    } else {
        result = load_module(window[offset..offset+last-first], states, buf, launch);
    }
    module_window(0, 0);
    return result;
}

fn load_module(file: const u8[:], states: u8[:], buf: u8[:], launch: u64[:]) -> u32 {
    let reason = prepare_image(file,buf);
    if reason != 0 { return reject_image(reason); }
    let next = count_tables();
    if nframes > INITIAL_FRAMES || nframes*PAGE > buf.len { return reject_image(34); }
    if nframes > boot_pages || nframes > pool_pages { return reject_image(50); }
    var seeds: u64[2] = [0; 2];
    var layout: u8[2] = [0;2];
    if !random_pair(seeds) || !plan_layout(layout) { clear_pair(seeds[0]); return reject_image(51); }
    use_layout(layout[0],layout[1]);
    for i in nframes {
        set_pfn(i,(take_page(states)/PAGE) as u32);
        if physical(i) == 0 {
            clear_pair(seeds[0]);
            for j in i { if !give_page(states, physical(j)) { return 0xe601; } }
            return reject_image(35);
        }
    }
    if !open_work(buf,states) {
        clear_pair(seeds[0]);
        for i in nframes { if !give_page(states,physical(i)) { return 0xe601; } }
        return reject_image(35);
    }
    map_owned(nframes);
    let slot = module_index - (if fs_boot && !stream_boot { 2 } else { 1 });
    task_uid = launch_uid[slot];
    task_gid = launch_gid[slot];
    construct(file, buf, next, launch, seeds);
    clear_pair(seeds[0]);
    stdio_open = 7;
    task_allow = if console_boot { if ram_boot && !live_cd { 3 } else { 15 } } else { 31 };
    if console_boot && (disk_boot || fs_boot) && !ram_boot && !media_only { task_allow = 31; }
    // Only the read-only stream shell starts with stdin, fork and exec.
    if stream_boot { task_allow = 13; }
    page_cap = boot_pages;
    tick_cap = boot_ticks;
    spent = 0;
    accounted = 0;
    command_start = 0;
    app_status = 0;
    app_fault = 0;
    app_error = 0;
    first_leaf = next;
    app_live = true;
    report("APP BEGIN\n");
    return 1;
}

export fn avis_release(states: u8[:], buf: u8[:], procs: u8[:]) -> u32 {
    // Check removal before the unconditional wipe, including failed launches.
    if disk_boot {
        if ram_boot {
            if !console_boot && mounted && elf64(buf,TMP_AT+16) != 3 { app_status = 125; }
            tmp_release(buf,states);
        }
        for j in BANK*BLOCK { procs[DISK_AT+j] = 0; }
        mounted = false;
    }
    wire_drain(procs);
    if !proc_finish(buf,states,procs) { return 0xe607; }
    // Workspace pages are dynamic. Verify the retired records before
    // close_work wipes their backing pages and removes the last alias.
    for i in WORK_PAGES { if vm_clean(buf[WORK_AT+i*PAGE]) == 0 { return 0xe609; } }
    if app_live || nframes <= 0 || nframes > MAX_FRAMES { return 0xe602; }
    if !vm_close(buf,states) { return 0xe606; }
    for i in nframes { vm_wipe(buf,i*PAGE); }
    for i in nframes { if vm_clean(buf[i*PAGE]) == 0 { return 0xe603; } }
    map_owned(0);
    for i in nframes {
        let addr = physical(i);
        if !give_page(states, addr) || give_page(states, addr) { return 0xe604; }
        set_pfn(i,0);
    }
    if !close_work(buf,states) { return 0xe608; }
    if app_fault != 0 {
        report("\nAPP FAULT ");
        decimal(app_fault);
        serial_write(' ');
        decimal((app_error & 65535) as i64);
    } else {
        report("\nAPP EXIT ");
        decimal(app_status);
    }
    report(" REAP ");
    decimal(nframes);
    report(" OK\n");
    task_allow = 0;
    denied_total = 0;
    for i in denials.len { denials[i] = 0; }
    for i in program_name.len { program_name[i] = 0; }
    win_iat = 0;
    for i in win_slots.len { win_slots[i] = 0; }
    stdio_open = 0;
    tty_cr = false;
    tty_shift = 0;
    tty_e0 = false;
    creation_mask = 18;
    release_files();
    clear_tid = 0;
    robust_head = 0;
    nframes = 0;
    return 0;
}


// Test images use the runtime linker's normal absolute path. Never open a
// host file or execute a path supplied outside the mounted AVFS volume.
fn prepare_image(file: const u8[:], buf: const u8[:]) -> i64 {
    if win_image { pie = false; return win_validate(file); }
    pie = fs_boot && !disk_boot && file.len >= 18 && elf16(file,16) == 3;
    // Some ELF64 programs are linked at a fixed address but still need
    // ld.so. Do not pass a fixed-address program to the static parser
    // until we have checked for PT_INTERP within its header table.
    let fixed = stream_boot && stream_interpreter(file);
    if fixed { pie = true; }
    if !pie { return validate_image(file); }
    if media_only { return 47; }
    // Separate non-overlapping windows for the main image and interpreter.
    var offsets: u64[2] = [0; 2];
    if !random_pair(offsets) { return 51; }
    PIE_BASE = 0x400000 + (offsets[0] & 0x07fff000);
    LD_BASE = 0x10000000 + (offsets[1] & 0x07fff000);
    if fixed { PIE_BASE = 0; }
    clear_pair(offsets[0]);
    return validate_pair(file,buf[fs_start..fs_start+fs_size]);
}

fn validate_pair(file: const u8[:], volume: const u8[:]) -> i64 {
    load_count = 0;
    heap_base = 0;
    ld_header = 0;
    let main_error = parse_part(file,PIE_BASE);
    if main_error != 0 { return main_error; }
    if ld_header == 0 {
        if !stream_boot { return 48; }
        // Self-relocating PIE. There are no interpreter segments.
        ld_index = load_count;
        LD_BASE = 0;
        return 0;
    }
    let start = elf64(file,ld_header+8);
    let length = elf64(file,ld_header+32);
    if length > PATH_CAP { return 49; }
    if length < 3 || start > file.len as u64 || length > file.len as u64-start { return 48; }
    let n = (length as i64)-1;
    let at = start as i64;
    if file[at] != '/' || file[at+n] != 0 { return 48; }
    for i in n {
        if file[at+i] == 0 { return 48; }
        if i+2 <= n && file[at+i] == '.' && file[at+i+1] == '.' &&
           (i == 0 || file[at+i-1] == '/') && (i+2 == n || file[at+i+2] == '/') { return 48; }
        pathbuf[i] = file[at+i];
    }
    let node = resolve_path(volume,0xffffff9c,n);
    if node < 0 { return 46; }
    let ld = nodes[node];
    if ld.kind != 5 { return 47; }
    if ld.size > FS_CAP { return 50; }
    let main_pc = image_pc;
    let headers = phdr_va;
    let number = phnum;
    let saved_off = phoff;
    let heap = heap_base;
    ld_index = load_count;
    ld_src = fs_start+ld.offset;
    let code = parse_part(volume[ld.offset..ld.offset+ld.size],LD_BASE);
    if code == 30 || code == 50 { return 50; }
    if code != 0 { return 48; }
    ld_pc = image_pc;
    image_pc = main_pc;
    phdr_va = headers;
    phnum = number;
    phoff = saved_off;
    heap_base = heap;
    heap_end = heap;
    return 0;
}
