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
/* Multiboot entry (not a C call): EAX = magic, EBX = physical info address.
 * No return, no preserved registers or incoming stack. Disable interrupts,
 * clear DF, install GDT and identity map, then enter 64-bit mode. */
.global _start
.type _start, @function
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
/* Internal jump: EBP = magic. No return or preserved registers.
 * Save EBX to boot_info, install aligned RSP, call kernel_entry(EDI=magic). */
long_mode:
    mov $stack_top, %esp
    mov %ebp, %edi
    mov %ebx, %esi
    mov %rsi, boot_info(%rip)
    xor %ebp, %ebp
    call kernel_entry
    /* Keep the Goose return value in EAX for the boot test. */
idle:
    hlt
    jmp idle
.size _start, .-_start

/* SysV: EDI = error code, no return. No preservation required.
 * Entry RSP%16=8, no stack access. Disable interrupts and halt with EAX. */
.globl stop_boot
.type stop_boot, @function
stop_boot:
    cli
    mov %edi, %eax
    jmp idle
.size stop_boot, .-stop_boot

.section .data
.balign 8
gdt:
    .quad 0, 0x00af9a000000ffff, 0x00cf92000000ffff
    .quad 0x00cff2000000ffff, 0x00affa000000ffff
.globl tss_desc
tss_desc: .quad 0x0000890000000067, 0
gdt_ptr:
    .word gdt_ptr - gdt - 1
    .long gdt

.section .bss
.globl boot_info, pd, pml4
.balign 8
boot_info: .quad 0
.balign 4096
pml4: .skip 4096
pdpt: .skip 4096
pd:   .skip 4096
stack_bottom: .skip 8192
stack_top:

.section .note.GNU-stack,"",@progbits
