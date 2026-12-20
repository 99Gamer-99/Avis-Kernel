OUTPUT_FORMAT(elf64-x86-64)
ENTRY(boot_target)
boot_target = DEFINED(relocate) ? relocate : _start;
PHDRS {
    text PT_LOAD FILEHDR PHDRS FLAGS(5);
    data PT_LOAD FLAGS(6);
}
SECTIONS {
    image_start = 0x100000;
    . = image_start + SIZEOF_HEADERS;
    .multiboot : { KEEP(*(.multiboot)) } :text
    .text : { *(.text.start) *(.text .text.*) } :text
    .rodata ALIGN(4096) : { ro_start = .; *(.rodata .rodata.*) } :text
    .data ALIGN(4096) : { rw_start = .; *(.data .data.*) } :data
    load_end = .;
    .bss ALIGN(4096) (NOLOAD) : { *(.bss .bss.*) *(COMMON)
        resident_end = .;
        . += DEFINED(relocate) ? 64*4096 : 0;
    } :data
    bss_end = .;
    ASSERT(bss_end <= 0x200000, "kernel exceeds the initial identity map")
    ASSERT(DEFINED(user_end) ? user_end - user_code <= 4096 : 1, "user code exceeds one page")
    /DISCARD/ : { *(.comment .eh_frame .note.*) }
}
