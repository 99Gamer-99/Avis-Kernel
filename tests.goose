import src.boot;
import src.pages;

fn test_arena() {
    var a = Arena { capacity: 32, .. };
    assert(reserve(a, 0) == -1);
    assert(reserve(a, -1) == -1);
    assert(reserve(a, 1) == 0);
    assert(reserve(a, 17) == -1 && a.used == 1);
    assert(reserve(a, 16) == 16 && a.used == 32);
    assert(reserve(a, 1) == -1);
    assert(reserve(a, 0x7fffffffffffffff) == -1);
}

fn test_queue() {
    var pool: u8[(SLOT_COUNT - 1) * STACK_STRIDE + STACK_BYTES] = [0; (SLOT_COUNT - 1) * STACK_STRIDE + STACK_BYTES];
    var a = Arena { capacity: pool.len, .. };
    var s = Scheduler { .. };
    assert(select_next(s) == -1);
    assert(add_task(s, a, pool) == -1);
    assert(try_pause(s));
    assert(!try_pause(s));
    for i in SLOT_COUNT {
        assert(add_task(s, a, pool) == i);
        assert(s.tops[i] == i * STACK_STRIDE + STACK_BYTES);
        let base = i * STACK_STRIDE;
        assert(guard_ok(i, pool[base..base + STACK_BYTES]));
        for j in GUARD_BYTES {
            pool[base + j] = 0;
            assert(!guard_ok(i, pool[base..base + STACK_BYTES]));
            pool[base + j] = guard_byte(i);
        }
    }
    assert(add_task(s, a, pool) == -1);
    assert(select_next(s) == -1);
    resume_queue(s);
    for i in 1000 { assert(select_next(s) == i % SLOT_COUNT); }
    assert(try_pause(s));
    assert(select_next(s) == SLOT_COUNT - 1);
    resume_queue(s);
    assert(select_next(s) == 0);
}

fn test_formats_and_boot() {
    var data: u8[512] = [0; 512];
    var pool: u8[(TASK_COUNT - 1) * STACK_STRIDE + STACK_BYTES] = [0; (TASK_COUNT - 1) * STACK_STRIDE + STACK_BYTES];
    assert(avis_format(data[0..0]) == UNKNOWN);
    assert(prepare_boot(0, data, pool) == 1);
    assert(prepare_boot(MULTIBOOT_MAGIC, data, pool) == 2);
    data[0] = 0x7f; data[1] = 'E'; data[2] = 'L'; data[3] = 'F';
    data[4] = 1; data[5] = 1; data[6] = 1; data[40] = 52;
    assert(avis_format(data[0..52]) == ELF);
    data[4] = 2; data[52] = 64;
    for n in 64 { assert(avis_format(data[0..n]) == UNKNOWN); }
    assert(avis_format(data[0..64]) == ELF);
    assert(prepare_boot(MULTIBOOT_MAGIC, data, pool[0..pool.len - 1]) == 4);
    assert(prepare_boot(MULTIBOOT_MAGIC, data, pool) == 0);
    assert(pool[0] == 0xa5 && queue.current == 0 && arena.used == (TASK_COUNT - 1) * STACK_STRIDE + STACK_BYTES);
    assert(guard_ok(1, pool[STACK_STRIDE..pool.len]));
    assert(!guard_ok(0, pool[STACK_STRIDE..pool.len]));
    data[5] = 2;
    assert(avis_format(data) == UNKNOWN);

    data[0] = 'M'; data[1] = 'Z'; data[61] = 1;
    assert(avis_format(data) == UNKNOWN);
    data[256] = 'P'; data[257] = 'E';
    data[276] = 224; data[280] = 0x0b; data[281] = 1;
    for n in 504 { assert(avis_format(data[0..n]) == UNKNOWN); }
    assert(avis_format(data[0..504]) == PE);
    data[281] = 2;
    assert(avis_format(data) == PE);
    assert(prepare_boot(MULTIBOOT_MAGIC, data, pool) == 5);
    data[259] = 1;
    assert(avis_format(data) == UNKNOWN);
    data[259] = 0;
    for i in 4 { data[60 + i] = 0xff; }
    assert(avis_format(data) == UNKNOWN);
}

fn test_pages() {
    var cells: u8[517] = [0; 517];
    mark_pages(cells, 0x1fffff, 0x204fff, true);
    mark_pages(cells, 0x201ffe, 0x202001, false);
    assert(cells[511] == 0 && cells[512] == 1 && cells[513] == 0);
    assert(cells[514] == 0 && cells[515] == 1 && cells[516] == 0);
    assert(exercise_pages(cells) == 2);
    assert(!give_page(cells, -4096) && !give_page(cells, 0x201000));
    assert(!low_range(0x9fbff, 2, 0x120000));
    assert(!low_range(0x100000, 1, 0x120000));
    assert(low_range(0x1ff000, 4096, 0x120000));
    assert(!low_range(0x1ff000, 4097, 0x120000));
}

fn test_limits() {
    let max = 0x7fffffffffffffff;
    let high = ~(0 as u64);
    assert(valid_span(high - 1, 1) && !valid_span(high - 1, 2));
    assert(!valid_span(0, 0) && !valid_span(high, 1));
    assert(fits_records(max / 16, 16) && !fits_records(max / 16 + 1, 16));
    assert(!fits_records(-1, 16) && !fits_records(max, 0));
    assert(!low_range(max, 1, 0x110000) && !low_range(0x500, max, 0x110000));
    var a = Arena { capacity: max, used: max - 15 };
    assert(reserve(a, 15) == max - 15 && a.used == max);
    assert(reserve(a, 1) == -1 && a.used == max);
    var q = Scheduler { current: max, paused: true, .. };
    assert(select_next(q) == -1);
    print("Avis: address, size and counter boundaries OK");
}

var firmware: u8[0x200000-LOW_START];
fn field(at: i64, value: u64) {
    for i in 8 { firmware[at-LOW_START+i] = ((value >> (8*i)) & 255) as u8; }
}

fn test_layout() {
    field(0x600,72);
    field(0x614,1);
    field(0x618,0x800);
    field(0x62c,48);
    field(0x630,0x700);
    field(0x700,20);
    field(0x704,0x100000);
    field(0x70c,0x700000);
    field(0x714,1);
    field(0x718,20);
    field(0x71c,0x7ffffe);
    field(0x724,1);
    field(0x72c,2);
    field(0x800,0x7fe000007fd000);
    assert(plan_pages(firmware,0x600,0x190000,40));
    assert(meta_base == 0x7fb000 && meta_end == 0x7fd000 && frame_count == 2048);
    var states: u8[2048] = [0;2048];
    assert(map_pages(firmware,0x600,0x190000,states));
    assert(states[2042] == FREE_PAGE && states[2043] == 0 && states[2044] == 0 && states[2045] == 0 && states[2047] == 0);
    // Reserved entries must not wrap even if usable RAM is otherwise valid.
    field(0x724,~0);
    assert(!plan_pages(firmware,0x600,0x190000,40));
    field(0x724,1);
    field(0x70c,0x101000);
    assert(!plan_pages(firmware,0x600,0x190000,40));
    field(0x70c,0x100000000);
    assert(!plan_pages(firmware,0x600,0x190000,32));
    field(0x70c,0x10000000000);
    assert(!plan_pages(firmware,0x600,0x190000,48));
    field(0x70c,~0);
    assert(!plan_pages(firmware,0x600,0x190000,40));
}

fn main() {
    test_limits();
    test_layout();
    test_pages();
    test_arena();
    test_queue();
    test_formats_and_boot();
    print("Avis: pages, arena, scheduler, ELF/PE and boot checks passed");
}
