// Four page-table frames plus code, data and stack per address space.
let SPACE_SIZE = 7;
extern fn vm_pages(slot: i64, physical: const i64&, retire: i64) -> u32;
extern fn vm_enter(slot: i64, root: i64) -> u64;
extern fn vm_leave(slot: i64, root: i64, frame: u64) -> u64;

var physical: i64[2 * SPACE_SIZE];
var live: bool[2];
var saved_host: u64;
var active: i64;
var phase: i64;
var retired: i64;
var unexpected: bool;

fn release_space(states: u8[:], slot: i64) -> bool {
    let base = slot * SPACE_SIZE;
    if physical[base] == 0 || vm_pages(slot, physical[base], 1) != 0 { return false; }
    for i in SPACE_SIZE {
        if !give_page(states, physical[base + i]) { return false; }
        physical[base + i] = 0;
    }
    retired += 1;
    return true;
}

export fn avis_prepare_users(states: u8[:]) -> u32 {
    for i in physical.len {
        physical[i] = take_page(states);
        if physical[i] == 0 {
            for j in i { if !give_page(states, physical[j]) { return 0xe403; } }
            return 0xe404;
        }
    }
    for slot in 2 {
        if vm_pages(slot, physical[slot * SPACE_SIZE], 0) != 0 { return 0xe405; }
        live[slot] = true;
    }
    return 0;
}

fn user_event(frame: const u64[:], sp: u64, cr2: u64) -> u64 {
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
    if frame[15] == 14 {
        live[slot] = false;
        if slot == 0 && phase == 2 && frame[16] == 7 && cr2 == 0x40000000 && value == 42 {
            report("PF A WRITE RX STOP\n");
        } else {
            unexpected = true;
            report("UNEXPECTED USER PF\n");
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
    return 1;
}
