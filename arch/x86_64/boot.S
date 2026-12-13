/* Multiboot v1 enters in 32-bit protected mode. The explicit load fields
 * let a 32-bit loader place our ELF64 file, including its ELF header. */
.set MAGIC, 0x1badb002
.set FLAGS, 0x10000
.section .multiboot,"a"
.balign 4
header:
    .long MAGIC, FLAGS, -(MAGIC + FLAGS)
    .long header, image_start, load_end, bss_end, _start

.section .text.start,"ax"
.code32
.global _start
_start:
    cli
    cld
    mov %eax, %ebp
    lgdt gdt_ptr
    mov $16, %ax
    mov %ax, %ds
    mov %ax, %es
    mov %ax, %ss

    /* Multiboot zeroes BSS, including the unused page table entries.
     * Map the first 2 MiB to itself with one large page. */
    movl $(pdpt + 3), pml4
    movl $(pd + 3), pdpt
    movl $0x83, pd
    mov %cr4, %eax
    or $0x20, %eax             /* PAE */
    mov %eax, %cr4
    mov $pml4, %eax
    mov %eax, %cr3
    mov $0xc0000080, %ecx     /* EFER */
    rdmsr
    or $0x100, %eax            /* long mode */
    wrmsr
    mov %cr0, %eax
    or $0x80000000, %eax       /* paging */
    mov %eax, %cr0
    ljmp $8, $long_mode

.code64
long_mode:
    mov $stack_top, %esp
    mov %ebp, %edi
    xor %ebp, %ebp
    call kernel_entry
    /* Keep the Goose return value in EAX for the boot test. */
idle:
    hlt
    jmp idle

.section .data
.balign 8
gdt:
    .quad 0, 0x00af9a000000ffff, 0x00cf92000000ffff
gdt_ptr:
    .word gdt_ptr - gdt - 1
    .long gdt

.section .bss
.balign 4096
pml4: .skip 4096
pdpt: .skip 4096
pd:   .skip 4096
stack_bottom: .skip 8192
stack_top:

.section .note.GNU-stack,"",@progbits
