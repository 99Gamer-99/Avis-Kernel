// Four page-table frames plus code, data and stack per address space.
let SPACE_SIZE = 7;
extern fn vm_pages(slot: i64, physical: const i64&, operation: i64, trial: i64) -> u32;
extern fn vm_enter(slot: i64, root: i64) -> u64;
extern fn vm_leave(slot: i64, root: i64, frame: u64) -> u64;

var physical: i64[2 * SPACE_SIZE];
var live: bool[2];
var saved_host: u64;
var active: i64;
var phase: i64;
var retired: i64;
var unexpected: bool;
var trial: i64;
var metadata: u64;
let TRIALS = 8;

fn release_space(states: u8[:], slot: i64) -> bool {
    let base = slot * SPACE_SIZE;
    if retired >= 2 || physical[base] == 0 || vm_pages(slot, physical[base], 1, trial) != 0 { return false; }
    for i in SPACE_SIZE {
        if !give_page(states, physical[base + i]) { return false; }
        if give_page(states, physical[base + i]) { return false; }
        physical[base + i] = 0;
    }
    retired += 1;
    return true;
}

fn prepare_pair(states: u8[:]) -> u32 {
    active = 0;
    phase = 0;
    retired = 0;
    for i in physical.len {
        physical[i] = take_page(states);
        if physical[i] == 0 {
            for j in i { if !give_page(states, physical[j]) { return 0xe403; } }
            return 0xe404;
        }
    }
    for slot in 2 {
        let base = slot * SPACE_SIZE;
        // Dirty the frames as a separate owner. They must pass through the
        // real allocator and return in the same order before mapping.
        if vm_pages(slot, physical[base], 2, trial) != 0 { return 0xe405; }
        for i in SPACE_SIZE {
            if !give_page(states, physical[base+i]) { return 0xe408; }
        }
        for i in SPACE_SIZE {
            if take_page(states) != physical[base+i] { return 0xe409; }
        }
        if vm_pages(slot, physical[base], 0, trial) != 0 { return 0xe405; }
        live[slot] = true;
    }
    return 0;
}

export fn avis_prepare_users(states: u8[:], table: u64) -> u32 {
    metadata = table;
    // Run all isolation, CR3 and wipe trials above 4 GiB when possible.
    var p = 0x100000;
    var found = 0;
    while p < states.len && found < physical.len {
        if states[p] == FREE_PAGE { found += 1; }
        p += 1;
    }
    if found == physical.len { cursor = 0x100000; }
    return prepare_pair(states);
}

// Each invocation runs one bounded pair. A fault of a different type or
// at a different address is a failed test, never a successful isolation probe.
fn expected_fault(vector: u64, error: u64, addr: u64) -> bool {
    if trial == 7 {
        if vector != 13 || error != 0 { return false; }
        report("GP A CLI STOP\n");
        return true;
    }
    if vector != 14 { return false; }
    if trial == 0 && error == 7 && addr == 0x40000000 {
        report("PF A WRITE RX STOP\n");
    } else if trial == 1 && error == 7 && addr == metadata {
        report("PF A KERNEL WRITE STOP\n");
    } else if trial == 2 && error == 5 && addr == metadata {
        report("PF A KERNEL READ STOP\n");
    } else if trial == 3 && error == 21 && addr == 0x40001008 {
        report("PF A NX DATA STOP\n");
    } else if trial == 4 && error == 6 && addr == 0x40002ff8 {
        report("PF A GUARD LOW STOP\n");
    } else if trial == 5 && error == 6 && addr == 0x40004000 {
        report("PF A GUARD HIGH STOP\n");
    } else if trial == 6 && error == 21 && addr == 0x40003000 {
        report("PF A NX STACK STOP\n");
    } else { return false; }
    return true;
}

fn user_event(frame: const u64[:], sp: u64, cr2: u64) -> u64 {
    if phase >= 4 || trial >= TRIALS { return 0; }
    let slot = active;
    let root = physical[slot * SPACE_SIZE];
    if frame[15] == 49 && frame[18] == 8 && saved_host == 0 && live[slot] {
        saved_host = sp;
        return vm_enter(slot, root);
    }
    if saved_host == 0 || frame[18] != 0x23 || frame[21] != 0x1b { return 0; }
    let value = vm_leave(slot, root, sp);
    let host = saved_host;
    saved_host = 0;
    // A user fault retires only the current owner. Never return to its RIP.
    if frame[15] == 14 || frame[15] == 13 {
        live[slot] = false;
        if slot != 0 || phase != 2 || value != 42 || !expected_fault(frame[15], frame[16], cr2) {
            unexpected = true;
            report("UNEXPECTED USER FAULT\n");
        }
    } else if frame[15] == 128 && frame[14] == 1 && frame[10] == value &&
              frame[20] == 0x40003ff8 && phase == slot && phase < 2 &&
              ((slot == 0 && value == 42) || (slot == 1 && value == 1)) {
        if slot == 0 { report("USER A 42\n"); } else { report("USER B 1\n"); }
    } else if frame[15] == 128 && frame[14] == 2 && frame[10] == 2 && value == 2 &&
              frame[20] == 0x40004000 && slot == 1 && phase == 3 && retired == 1 {
        live[slot] = false;
        report("USER B 2 EXIT\n");
    } else {
        live[slot] = false;
        unexpected = true;
        report("USER STATE FAIL\n");
    }
    phase += 1;
    return host;
}

// Called only back on the host stack and CR3. No live return frame is freed.
export fn avis_reap(states: u8[:]) -> u32 {
    if !live[active] && !release_space(states, active) { return 0xe406; }
    if live[1-active] { active = 1-active; }
    if live[active] { return 0; }
    if unexpected || retired != 2 || phase != 4 { return 0xe407; }
    report("RECLAIM 14 ISOLATION OK\n");
    trial += 1;
    if trial == TRIALS { cursor = FIRST_PAGE; return 1; }
    return prepare_pair(states);
}
