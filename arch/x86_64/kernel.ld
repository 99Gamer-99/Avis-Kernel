OUTPUT_FORMAT(elf64-x86-64)
ENTRY(_start)
PHDRS {
    text PT_LOAD FILEHDR PHDRS FLAGS(5);
    data PT_LOAD FLAGS(6);
}
SECTIONS {
    image_start = 0x100000;
    . = image_start + SIZEOF_HEADERS;
    .multiboot : { KEEP(*(.multiboot)) } :text
    .text : { *(.text.start) *(.text .text.*) } :text
    .rodata : { *(.rodata .rodata.*) } :text
    .data ALIGN(4096) : { *(.data .data.*) } :data
    load_end = .;
    .bss ALIGN(4096) (NOLOAD) : { *(.bss .bss.*) *(COMMON) } :data
    bss_end = .;
    ASSERT(bss_end <= 0x200000, "kernel exceeds the initial identity map")
    /DISCARD/ : { *(.comment .eh_frame .note.*) }
}
