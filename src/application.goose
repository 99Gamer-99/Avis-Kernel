import src.disk;
import src.serial;

// The supervisor window exists only in the host root. Page indices in it
// are private to this run. No file, stack or syscall input supplies a PFN.
extern fn app_window(frames: const i64&, count: i64);
extern fn module_window(first: i64, last: i64);
extern fn app_seed() -> u64;
var program_name: u8[64];
var clear_tid: u64;
var robust_head: u64;
var owned: i64[MAX_FRAMES];
var nframes: i64;
// At most two directories per LOAD plus stack, heap and three parent tables.
var pts: u8[512];
var app_live: bool;
var app_status: i64;
var app_fault: i64;
var app_error: u64;
var first_leaf: i64;
var option42: bool;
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
    if (flags & 8) == 0 { return false; }
    module_total = word32(low, info+20);
    module_list = word32(low, info+24);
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
    var leaves = STACK_PAGES;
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
    var pte = (owned[index] as u64) | 5;
    if (flags & 2) != 0 { pte |= 2; }
    if (flags & 1) == 0 { pte |= (1 as u64) << 63; }
    put64(buf, offset, pte);
}

// argc, argv[], NULL, envp terminator, then ELF auxiliary pairs. The
// empty words and string terminators are in a freshly cleared page.
var startup_aux: i64;
fn startup(stack: u8[:]) -> u64 {
    for i in program_name.len { stack[PAGE-80+i] = program_name[i]; }
    // Non-cryptographic variation for libc startup, never a kernel secret.
    put64(stack, PAGE-96, app_seed());
    put64(stack, PAGE-88, app_seed());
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
                    put64(stack,at+24+8*index,(STACK_END-1328+j) as u64);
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
        put64(stack, aux+120+16*i, 1000);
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
    return (STACK_END - PAGE + at) as u64;
}

fn construct(file: const u8[:], buf: u8[:], next: i64, launch: u64[:]) {
    for i in nframes*PAGE { buf[i] = 0; }
    put64(buf, 0, (owned[1] as u64) | 7);
    put64(buf, PAGE, (owned[2] as u64) | 7);
    put64(buf, 2*PAGE, launch[3] | 3);
    for d in pts.len {
        if pts[d] != 0 { put64(buf, 2*PAGE + 8*d, (owned[pts[d] as i64] as u64) | 7); }
    }
    var index = next;
    for i in load_count {
        let s = loads[i];
        let dest = index*PAGE + s.va - s.base;
        if pie && i >= ld_index {
            for j in s.size { buf[dest+j] = buf[ld_src+s.offset+j]; }
        } else {
            for j in s.size { buf[dest+j] = file[s.offset+j]; }
        }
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
    for j in STACK_PAGES { install(buf, STACK_BASE+j*PAGE, index+j, 6); }
    index += STACK_PAGES-1;
    launch[4] = ((module_index-1) % 2) as u64;
    launch[0] = owned[0] as u64;
    launch[1] = if pie { ld_pc } else { image_pc };
    launch[2] = startup(buf[index*PAGE..(index+1)*PAGE]);
}

fn reject_image(reason: i64) -> u32 {
    if fs_boot && module_index == 1 { module_index = module_total; }
    report("ELF REJECT ");
    decimal(reason);
    if reason == 7 { report(" ET_DYN desteklenmiyor, dinamik yükleyici desteklenmiyor"); }
    if reason == 46 { report(" ENOENT"); }
    if reason == 47 { report(" EACCES"); }
    if reason == 48 { report(" ENOEXEC"); }
    if reason == 49 { report(" ENAMETOOLONG"); }
    if reason == 50 { report(" ENOMEM"); }
    if reason == 8 { report(" ET_REL desteklenmiyor"); }
    if reason == 16 { report(" dinamik yükleyici desteklenmiyor"); }
    serial_write(10);
    return 2;
}

// 0 end of queue, 1 ready, 2 rejected, any other status is a kernel error.
export fn avis_load(low: const u8[:], states: u8[:], buf: u8[:], launch: u64[:], window: const u8[:]) -> u32 {
    if clear_tid != 0 || robust_head != 0 { return 0xe605; }
    if module_index >= module_total {
        if fs_count > 0 { fs_window(0); fs_count = 0; }
        return 0;
    }
    let mod = module_list + module_index*16;
    module_index += 1;
    let first = word32(low, mod);
    let last = word32(low, mod+4);
    if (!fs_boot && (last > 0x400000 || first >= last)) || first >= last || last > 0x800000 || !module_ram[module_index-1] { return reject_image(44); }
    if last-first > MAX_FILE && !(fs_boot && module_index == 1) { return reject_image(33); }
    if ram_boot && module_index == 1 && last-first > PACKAGE_MAX { return reject_image(33); }
    let offset = first % PAGE;
    if offset + last-first > window.len { return reject_image(44); }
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
            if ram_boot { fs_count = 1; }
            fs_start = 0x600000+offset;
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
    for i in nframes {
        owned[i] = take_page(states);
        if owned[i] == 0 {
            for j in i { if !give_page(states, owned[j]) { return 0xe601; } }
            return reject_image(35);
        }
    }
    app_window(owned[0], nframes);
    construct(file, buf, next, launch);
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
            if mounted && elf64(buf,TMP_AT+16) != 3 { app_status = 125; }
            tmp_release(buf,states,procs);
        }
        for j in BANK*BLOCK { procs[DISK_AT+j] = 0; }
        mounted = false;
    }
    if net_port != 0 { wire_drain(procs); }
    if !proc_finish(buf,states,procs) { return 0xe607; }
    if app_live || nframes <= 0 || nframes > MAX_FRAMES { return 0xe602; }
    if !vm_close(buf,states) { return 0xe606; }
    for i in nframes*PAGE { buf[i] = 0; }
    for i in nframes*PAGE { if buf[i] != 0 { return 0xe603; } }
    app_window(owned[0], 0);
    for i in nframes {
        let addr = owned[i];
        if !give_page(states, addr) || give_page(states, addr) { return 0xe604; }
        owned[i] = 0;
    }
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
    pie = fs_boot && !disk_boot && file.len >= 18 && elf16(file,16) == 3;
    if !pie { return validate_image(file); }
    // Separate non-overlapping windows for the main image and interpreter.
    PIE_BASE = 0x400000 + (app_seed() & 0x07fff000);
    LD_BASE = 0x10000000 + (app_seed() & 0x07fff000);
    return validate_pair(file,buf[fs_start..fs_start+fs_size]);
}

fn validate_pair(file: const u8[:], volume: const u8[:]) -> i64 {
    load_count = 0;
    heap_base = 0;
    ld_header = 0;
    let main_error = parse_part(file,PIE_BASE);
    if main_error != 0 { return main_error; }
    if ld_header == 0 { return 48; }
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
    if ld.size > MAX_FILE { return 50; }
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
