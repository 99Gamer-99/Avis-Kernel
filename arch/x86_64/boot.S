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

    /* Build the final low mapping before paging. Multiboot zeroes BSS.
     * No kernel write+execute window, even during early C/Goose calls. */
    mov %ebx, %esi
    mov $0x80000001, %eax
    cpuid
    test $0x100000, %edx
    jnz 1f
    mov $0xe401, %eax
0:  hlt
    jmp 0b
1:  mov %esi, %ebx
    movl $(pdpt + 3), pml4
    movl $(pd + 3), pdpt
    movl $(kernel_pt + 3), pd
    xor %ecx, %ecx
.Lpage:
    mov %ecx, %eax
    shl $12, %eax
    cmp $guard_start, %eax
    jb .Lmapped
    jbe .Lnext
    cmp $stack_top, %eax
    jb .Lmapped
    cmp $guard_end, %eax
    jae .Lmapped
    mov %eax, %edx
    sub $guard_start, %edx
    and $0x3000, %edx
    jz .Lnext
    cmp $0x3000, %edx
    je .Lnext
.Lmapped:
    or $1, %eax
    cmp $image_start, %eax
    jb .Lrw
    cmp $ro_start, %eax
    jb .Lpte
    cmp $rw_start, %eax
    jb .Lnx
.Lrw:
    or $2, %eax
.Lnx:
    movl $0x80000000, kernel_pt+4(,%ecx,8)
.Lpte:
    mov %eax, kernel_pt(,%ecx,8)
.Lnext:
    inc %ecx
    cmp $512, %ecx
    jb .Lpage
    mov %cr4, %eax
    or $0x20, %eax             /* PAE */
    mov %eax, %cr4
    mov $pml4, %eax
    mov %eax, %cr3
    mov $0xc0000080, %ecx     /* EFER */
    rdmsr
    or $0x900, %eax            /* long mode + NX */
    wrmsr
    mov %cr0, %eax
    or $0x80010000, %eax       /* paging + supervisor WP */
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
    /* Per-boot variation only. RDTSC is not a cryptographic RNG. */
    rdtsc
    shl $32, %rdx
    or %rdx, %rax
    imul $0x45d9f3b, %rax, %rax
    and $-256, %rax
    or $0x100, %rax
    mov %rax, __stack_chk_guard(%rip)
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
    cld
    mov %edi, %eax
    jmp idle
.size stop_boot, .-stop_boot

/* GCC failure hook. No arguments or return, no registers preserved.
 * Normal RSP%16=8. Do not log memory or use the compromised stack. */
.globl __stack_chk_fail
.type __stack_chk_fail,@function
__stack_chk_fail:
    mov $0xe501, %edi
    jmp stop_boot
.size __stack_chk_fail,.-__stack_chk_fail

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
.globl page_state, page_count
/* Virtual address only. No PFN storage in the kernel image. */
.set page_state, 0x2000000
page_count: .quad 0
.globl __stack_chk_guard
__stack_chk_guard: .quad 0
.balign 4096
pml4: .skip 4096
pdpt: .skip 4096
pd:   .skip 4096
.globl kernel_pt, guard_start, guard_end, pool, irq_stacks, user_stacks, emergency_top
kernel_pt: .skip 4096

/* Each slot has an absent page on each side, including the IST stack. */
.macro protected_stack name
    .skip 4096
\name: .skip 8192
    .skip 4096
.endm
guard_start:
    .skip 4096
stack_bottom: .skip 57344  /* Goose initializes global arrays here. */
    .skip 4096
    protected_stack pool
    protected_stack pool_b
    protected_stack irq_stacks
    protected_stack irq_b
    protected_stack user_stacks
    protected_stack user_b
    protected_stack emergency
guard_end:
.set stack_top, stack_bottom+57344
.set emergency_top, emergency+8192

.section .note.GNU-stack,"",@progbits
