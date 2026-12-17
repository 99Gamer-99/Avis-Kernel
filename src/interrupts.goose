import src.serial;
import src.preempt;
import src.spaces;

fn report(msg: const u8[:]) {
    for i in msg.len { serial_write(msg[i]); }
}

var ticks_seen: u64;
var breakpoint_seen: bool;

// Interrupt gates clear IF. No allocation, no second active export.
export fn avis_irq(frame: u64[:], sp: u64, ticks: u64, cr2: u64) -> u64 {
    if frame.len != 22 { return 0; }
    if frame[15] == 49 || frame[18] == 0x23 { return user_event(frame, sp, cr2); }
    if frame[16] != 0 { return 0; }
    if frame[15] == 3 && !breakpoint_seen {
        breakpoint_seen = true;
        return sp;
    }
    if ticks_seen == 4 { return schedule_irq(frame, sp, ticks); }
    if ticks_seen > 3 || frame[15] != 32 || !breakpoint_seen || ticks != ticks_seen + 1 { return 0; }
    ticks_seen = ticks;
    report("IRQ ");
    serial_write(('0' + ticks) as u8);
    serial_write(10);
    return sp;
}

export fn avis_masked() -> u32 {
    if ticks_seen != 4 { return 0xe101; }
    report("IRET OK MASKED 0\n");
    return 0;
}
