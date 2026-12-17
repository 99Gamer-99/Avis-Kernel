/* Linked only into build/abi-test, against the real boot, UART and switch objects. */
.section .rodata
.Lbytes: .ascii "B\0I\n!"       /* only the first four bytes should appear */

.bss
.balign 16
.set .Lstack_a, pool
.set .Ltop_a, pool+8192
.set .Lstack_b, pool+16384
.set .Ltop_b, pool+24576
.Lboot_sp: .quad 0
.Lsp_a: .quad 0
.Lsp_b: .quad 0
.Lexpected_sp: .quad 0
.Lround: .quad 0

.text
/* Tag both halves by context and register. Vary the low byte by round.
 * Recompute from memory after the switch without trusting any register. */
.macro registers op, tag, counter
    movabs $\tag, %r10
    add \counter(%rip), %r10
    movabs $0x0100000001000000, %r11
    .irp reg,rbx,rbp,r12,r13,r14,r15
        add %r11, %r10
        \op %r10, %\reg
        .ifc \op,cmp
            jne .Lfail
        .endif
    .endr
.endm

.macro checked_call fn
    call \fn
    cmp .Lexpected_sp(%rip), %rsp
    jne .Lfail
    registers cmp, 0x1234567812345600, .Lround
.endm

.macro init_task slot, stack, sp
    lea \stack(%rip), %rdi
    mov $8192, %esi
    mov $\slot, %edx
    lea \sp(%rip), %rcx
    lea .Lboot_sp(%rip), %r8
    checked_call context_init
    cmp $\stack+8192-72, %rax
    jne .Lfail
    mov %rax, \sp(%rip)
.endm

/* Test host, SysV: EDI = Multiboot magic. No return or preserved registers.
 * Entry RSP%16=8, 0 before calls. Exercise COM1 and boot -> A -> B -> boot. */
.globl kernel_entry
.type kernel_entry, @function
kernel_entry:
    sub $8, %rsp
    test $15, %rsp
    jne .Lfail
    cmp $0x2badb002, %edi
    jne .Lfail
    mov %rsp, .Lexpected_sp(%rip)
    registers mov, 0x1234567812345600, .Lround
    checked_call serial_init
    mov $0x3fa, %dx
    in %dx, %al                   /* IIR bits 7:6 report enabled FIFOs */
    and $0xc0, %al
    cmp $0xc0, %al
    jne .Lfifo_fail
    mov $0x3fb, %dx
    in %dx, %al
    cmp $3, %al                   /* 8N1, data register accessible */
    jne .Lfail
    mov $0x3f9, %dx
    in %dx, %al
    test %al, %al                 /* no UART interrupts */
    jne .Lfail
    mov $0x3fb, %dx
    mov $0x83, %al
    out %al, %dx                  /* read back the baud divisor */
    mov $0x3f8, %dx
    in %dx, %al
    cmp $1, %al
    jne .Lfail
    inc %dx
    in %dx, %al
    test %al, %al
    jne .Lfail
    mov $0x3fb, %dx
    mov $3, %al
    out %al, %dx
    mov $65, %edi
    checked_call serial_write
    mov $0x200000, %edi           /* unmapped: zero length must not dereference */
    xor %esi, %esi
    checked_call serial_write_str
    mov $-1, %rdi                /* End would wrap. Do not even read byte 0. */
    mov $2, %esi
    checked_call serial_write_str
    lea .Lbytes(%rip), %rdi
    mov $4, %esi
    checked_call serial_write_str

    init_task 0, .Lstack_a, .Lsp_a
    init_task 1, .Lstack_b, .Lsp_b
.Lcycle:
    registers mov, 0x1234567812345600, .Lround
    mov .Lsp_a(%rip), %rsi
    lea .Lboot_sp(%rip), %rdi
    checked_call context_switch
    /* The first cycle starts both tasks, the other four resume them. */
    mov .Lround(%rip), %rax
    cmp %rax, .Ltop_a-16(%rip)
    jne .Lfail
    cmp %rax, .Ltop_b-16(%rip)
    jne .Lfail
    incq .Lround(%rip)
    cmpq $5, .Lround(%rip)
    jb .Lcycle
    mov $0x414249, %edi
    call stop_boot
.Lfifo_fail:
    mov $0xbad8, %edi
    call stop_boot
.Lfail:
    mov $0xbad5, %edi
    call stop_boot
.size kernel_entry, .-kernel_entry

.macro task slot, top, sp, next, tag
    cmp $\top-24, %rsp
    jne .Lbad_frame
    cmp $\slot, %rdi
    jne .Lbad_frame
    cmp $\top-16, %rsi
    jne .Lbad_frame
    cmpq $0, (%rsi)
    jne .Lbad_frame
    cmp $\top-8192, %rcx
    jne .Lbad_frame
    cmp $\sp, %r13
    jne .Lbad_frame
    sub $8, %rsp
1:  registers mov, \tag, \top-16
    lea \sp(%rip), %rdi
    mov \next(%rip), %rsi
    call context_switch
    cmp $\top-32, %rsp
    jne .Lfail
    registers cmp, \tag, \top-16
    incq \top-16(%rip)
    jmp 1b
.endm

/* ABI-only task, SysV: RDI=slot, RSI=&counter, RDX=boot RSP, RCX:R8=stack.
 * No return or caller to restore. Entry RSP%16=8, 0 before each switch.
 * Check the initial frame, then verify six registers and RSP on every resume. */
.globl avis_step
.type avis_step, @function
avis_step:
    test %rbp, %rbp
    jne .Lbad_frame
    cmp $.Lboot_sp, %r14
    jne .Lbad_frame
    cmp $8192, %r8
    jne .Lbad_frame
    mov .Lexpected_sp(%rip), %rax
    sub $56, %rax
    cmp %rax, %rdx
    jne .Lbad_frame
    test %rdi, %rdi
    jne .Ltask_b
    task 0, .Ltop_a, .Lsp_a, .Lsp_b, 0xa03957bca0395700
.Ltask_b:
    task 1, .Ltop_b, .Lsp_b, .Lboot_sp, 0xb02468deb0246800
.Lbad_frame:
    mov $0xbad6, %edi
    jmp stop_boot
.size avis_step, .-avis_step

.section .note.GNU-stack,"",@progbits
