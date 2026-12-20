import src.syscall;
import src.boot;
import src.serial;
import src.interrupts;
import src.pages;

// Each task has a Goose continuation as well as its own CPU stack.
var counts: i64[TASK_COUNT];
var saved_sp: u64[TASK_COUNT];
var tasks: task[TASK_COUNT] = [task { 0 }, task { 1 }];

extern fn context_init(stack: u8[:], slot: i64, saved: u64&, boot: u64&) -> u64;

export fn avis_boot(magic: u32, image: const u8[:], pool: u8[:],
                    boot_sp: u64&, first_sp: u64&) -> u32 {
    serial_init();
    let status = prepare_boot(magic, image, pool);
    if status != 0 { return status; }
    serial_text("AVIS\n");
    for slot in TASK_COUNT {
        let top = queue.tops[slot];
        let stack = pool[top - STACK_BYTES..top];
        saved_sp[slot] = context_init(stack, slot, saved_sp[slot], boot_sp);
    }
    first_sp = saved_sp[queue.current];
    return 0;
}

fn write_count(slot: i64, counter: i64) {
    serial_write(('A' + slot) as u8);
    serial_write('=');
    serial_write(('0' + counter) as u8);
}

// Suspend inside the loop. Neither the local count nor the peer snapshot
// is reconstructed from the scheduler when this task runs again.
coro fn task(slot: i64) -> i64 yield i64 resume i64 {
    var counter = 0;
    loop {
        if counter < 0 || counter >= ROUNDS { return -1; }
        counter += 1;
        write_count(slot, counter);
        serial_write(10);
        if counter == ROUNDS { return counter; }

        let before = counts[1 - slot];
        let restored = yield counter;
        if before < 0 || before >= ROUNDS || restored != counter || counts[1 - slot] != before + 1 { return -1; }
    }
}

// Resume only on the owning stack. Leave the export before switching RSP.
export fn avis_step(slot: i64, counter: i64&, boot_sp: u64, stack: const u8[:]) -> u64 {
    if slot < 0 || slot >= TASK_COUNT || slot != queue.current { return boot_sp; }
    if !guard_ok(slot, stack) || counter != counts[slot] || counter < 0 || counter >= ROUNDS {
        return boot_sp;
    }
    let value, suspended = resume(tasks[slot], counter);
    let observed = if suspended { value } else { result(tasks[slot]) };
    if observed != counter + 1 || suspended != (observed < ROUNDS) { return boot_sp; }
    counter = observed;
    counts[slot] = counter;
    if counts[0] == ROUNDS && counts[1] == ROUNDS { return boot_sp; }
    let next = select_next(queue);
    if next < 0 || next >= TASK_COUNT { return boot_sp; }
    return saved_sp[next];
}

export fn avis_finish(pool: const u8[:]) -> u32 {
    for slot in TASK_COUNT {
        let top = queue.tops[slot];
        if !guard_ok(slot, pool[top - STACK_BYTES..top]) {
            serial_text("CANARY FAIL ");
            serial_write(('A' + slot) as u8);
            serial_write(10);
            return 6;
        }
    }
    if counts[0] != ROUNDS || counts[1] != ROUNDS { return 7; }
    serial_text("FINAL ");
    write_count(0, counts[0]);
    serial_write(' ');
    write_count(1, counts[1]);
    serial_text(" CANARY OK\n");
    return BOOT_OK;
}

extern fn duo_count(length: i64) -> i64;
extern fn vm_width() -> i64;
extern fn vm_metadata(first: i64, pages: i64);
export fn avis_layout(low: const u8[:], info: u32, kernel_end: u64) -> i64 {
    if !plan_pages(low,info,kernel_end as i64,vm_width()) { return 0; }
    vm_metadata(meta_base,(frame_count+PAGE-1)/PAGE);
    return frame_count;
}

export fn avis_pages(low: const u8[:], info: u32, kernel_end: u64, states: u8[:]) -> u32 {
    if !map_pages(low, info, kernel_end as i64, states) {
        report("INVALID MAP\n");
        return 0xe301;
    }
    if !app_options(low, info) { return 0xe605; }
    // Even a boot without avis-run may carry large, unconsumed modules.
    if module_total == 0 && (word32(low,info) & 8) != 0 {
        let mods = word32(low,info+24);
        for i in word32(low,info+20) {
            let start = word32(low,mods+16*i);
            let stop = word32(low,mods+16*i+4);
            if start < (kernel_end as i64) || stop <= start || stop > states.len*PAGE { return 0xe301; }
            mark_pages(states,start as u64,stop as u64,false);
        }
    }
    // Filesystem profiles can carry a runtime and libraries above 4 MiB.
    // map_pages already checked each frame against firmware RAM ranges.
    if fs_boot {
        var prev = kernel_end as i64;
        for i in module_total {
            let base = word32(low,module_list+i*16);
            let end = word32(low,module_list+i*16+4);
            if !module_ram[i] || base < prev || end > 0x2800000 { return 0xe605; }
            mark_pages(states,base as u64,end as u64,false);
            prev = ((end+PAGE-1)/PAGE)*PAGE;
        }
    }
    let both = duo_count(states.len);
    if both < -1 { report("SMP START FAILED\n"); return 0xe303; }
    let count = exercise_pages(states);
    if count < 0 {
        report("INVALID PAGE\n");
        return 0xe302;
    }
    if both >= 0 {
        if both != count { report("SMP COUNT FAILED\n"); return 0xe304; }
        report("SMP 0+1 FREE MAP OK\n");
    }
    report("PAGES ");
    var divisor = 100000000;
    while divisor > count { divisor /= 10; }
    while divisor > 0 {
        serial_write(('0' + (count / divisor) % 10) as u8);
        divisor /= 10;
    }
    report(" EXHAUST REUSE OK\n");
    return 0;
}
