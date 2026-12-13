let SLOT_COUNT = 4;
let STACK_BYTES = 1024;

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
        let base = reserve(a, STACK_BYTES);
        if base < 0 { return -1; }
        // A marker at the low end of the downward-growing stack.
        pool[base] = 0xa5;
        s.tops[slot] = base + STACK_BYTES;
        return slot;
    }
    return -1;
}

fn select_next(s: Scheduler&) -> i64 {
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
