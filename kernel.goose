import src.memory;
import src.scheduler;
import src.format.elf;
import src.format.pe;

let UNKNOWN = 0;
let ELF = 1;
let PE = 2;
let MULTIBOOT_MAGIC = 0x2badb002;
let BOOT_OK = 0x41564953;  // AVIS in the halted CPU's result register

var arena: Arena;
var queue: Scheduler;

fn avis_format(data: const u8[:]) -> u32 {
    if is_elf(data) { return ELF; }
    if is_pe(data) { return PE; }
    return UNKNOWN;
}

export fn avis_boot(magic: u32, image: const u8[:], pool: u8[:]) -> u32 {
    if magic != MULTIBOOT_MAGIC { return 1; }
    let kind = avis_format(image);
    if kind == PE { return 5; }  // Recognized, but cannot boot as this ELF.
    if kind != ELF { return 2; }
    arena = Arena { capacity: pool.len, .. };
    queue = Scheduler { .. };
    if !try_pause(queue) { return 3; }
    let idle = add_task(queue, arena, pool);
    resume_queue(queue);
    if idle < 0 || select_next(queue) != idle { return 4; }
    return BOOT_OK;
}
