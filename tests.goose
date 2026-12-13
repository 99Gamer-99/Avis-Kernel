import kernel;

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
    var pool: u8[4096] = [0; 4096];
    var a = Arena { capacity: pool.len, .. };
    var s = Scheduler { .. };
    assert(select_next(s) == -1);
    assert(add_task(s, a, pool) == -1);
    assert(try_pause(s));
    assert(!try_pause(s));
    for i in SLOT_COUNT {
        assert(add_task(s, a, pool) == i);
        assert(s.tops[i] == (i + 1) * STACK_BYTES);
        assert(pool[i * STACK_BYTES] == 0xa5);
    }
    assert(add_task(s, a, pool) == -1);
    assert(select_next(s) == -1);
    resume_queue(s);
    for i in SLOT_COUNT { assert(select_next(s) == i); }
    assert(try_pause(s));
    assert(select_next(s) == SLOT_COUNT - 1);
    resume_queue(s);
    assert(select_next(s) == 0);
}

fn test_formats_and_boot() {
    var data: u8[512] = [0; 512];
    var pool: u8[1024] = [0; 1024];
    assert(avis_format(data[0..0]) == UNKNOWN);
    assert(avis_boot(0, data, pool) == 1);
    assert(avis_boot(MULTIBOOT_MAGIC, data, pool) == 2);
    data[0] = 0x7f; data[1] = 'E'; data[2] = 'L'; data[3] = 'F';
    data[4] = 1; data[5] = 1; data[6] = 1; data[40] = 52;
    assert(avis_format(data[0..52]) == ELF);
    data[4] = 2; data[52] = 64;
    for n in 64 { assert(avis_format(data[0..n]) == UNKNOWN); }
    assert(avis_format(data[0..64]) == ELF);
    assert(avis_boot(MULTIBOOT_MAGIC, data, pool[0..1023]) == 4);
    assert(avis_boot(MULTIBOOT_MAGIC, data, pool) == BOOT_OK);
    assert(pool[0] == 0xa5 && queue.current == 0 && arena.used == 1024);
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
    assert(avis_boot(MULTIBOOT_MAGIC, data, pool) == 5);
    data[259] = 1;
    assert(avis_format(data) == UNKNOWN);
    data[259] = 0;
    for i in 4 { data[60 + i] = 0xff; }
    assert(avis_format(data) == UNKNOWN);
}

fn main() {
    test_arena();
    test_queue();
    test_formats_and_boot();
    print("Avis: arena, scheduler, ELF/PE and boot checks passed");
}
