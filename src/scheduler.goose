let SLOT_COUNT = 4;
let STACK_BYTES = 8192;
let STACK_STRIDE = STACK_BYTES + 2 * 4096;
let GUARD_BYTES = 8;

fn guard_byte(slot: i64) -> u8 {
    return (0xa5 + slot) as u8;
}

fn guard_ok(slot: i64, stack: const u8[:]) -> bool {
    if stack.len != STACK_BYTES { return false; }
    for i in GUARD_BYTES {
        if stack[i] != guard_byte(slot) { return false; }
    }
    return true;
}

// A zero stack top marks an empty slot. Only the boot CPU runs at this stage.
struct Scheduler {
    tops: i64[SLOT_COUNT] = [0; SLOT_COUNT],
    current: i64 = -1,
    paused: bool = false
}

// Defer cooperative switches while modifying the run queue. Non-recursive.
fn try_pause(s: Scheduler&) -> bool {
    if s.paused { return false; }
    s.paused = true;
    return true;
}

fn resume_queue(s: Scheduler&) {
    s.paused = false;
}

fn add_task(s: Scheduler&, a: Arena&, pool: u8[:]) -> i64 {
    if !s.paused || pool.len != a.capacity { return -1; }
    for slot in SLOT_COUNT {
        if s.tops[slot] != 0 { continue; }
        // Adjacent slots each own one inaccessible 4 KiB guard at this seam.
        let gap = if slot == 0 { 0 } else { STACK_STRIDE - STACK_BYTES };
        let offset = reserve(a, gap + STACK_BYTES);
        if offset < 0 { return -1; }
        let base = offset + gap;
        // The stack grows down towards its guard.
        for i in GUARD_BYTES { pool[base + i] = guard_byte(slot); }
        s.tops[slot] = base + STACK_BYTES;
        return slot;
    }
    return -1;
}

fn select_next(s: Scheduler&) -> i64 {
    if s.current < -1 || s.current >= SLOT_COUNT { return -1; }
    if s.paused { return s.current; }
    for i in SLOT_COUNT {
        let slot = (s.current + i + 1) % SLOT_COUNT;
        if s.tops[slot] != 0 {
            s.current = slot;
            return slot;
        }
    }
    return -1;
}
