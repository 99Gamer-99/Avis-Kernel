extern fn hold_ticks() -> u64;
extern fn seed_irq(slot: i64) -> u64;
extern fn record_frame(index: i64, frame: const u64[:]);

var irq_sp: u64[2];
var progress: u64[2];
var host_frame: u64;
var slices: i64;
var busy_done: bool;

export fn avis_busy() -> u32 {
    // IF is set only inside hold_ticks. Both IRQs must return to this export.
    if hold_ticks() != 6 { return 0xe201; }
    busy_done = true;
    report("BUSY EXIT\n");
    return 0;
}

fn schedule_irq(frame: const u64[:], sp: u64, ticks: u64) -> u64 {
    if frame[15] == 48 && busy_done && host_frame == 0 && ticks == 6 {
        host_frame = sp;
        for i in 2 { irq_sp[i] = seed_irq(i); }
        report("DEFER 2 -> A\n");
        return irq_sp[0];
    }
    if frame[15] != 32 || slices >= 6 || ticks != (7 + slices) as u64 { return 0; }
    let slot = slices % 2;
    if sp != irq_sp[slot] || frame[20] != sp + 176 || frame[0] != (0xa0 + slot) as u64 {
        return 0;
    }
    if frame[3] <= progress[slot] { return 0; }
    record_frame(slices, frame);
    progress[slot] = frame[3];
    irq_sp[slot] = sp;
    report("PREEMPT ");
    serial_write(('A' + slot) as u8);
    serial_write(('1' + slices / 2) as u8);
    serial_write(10);
    slices += 1;
    if slices == 6 { return host_frame; }
    return irq_sp[1 - slot];
}
