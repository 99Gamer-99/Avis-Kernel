.bss
.balign 16
.globl idt
idt: .skip 256*16
.globl irq_ticks, irq_pending, goose_active
irq_ticks: .quad 0
irq_pending: .byte 0
goose_active: .byte 0
.balign 8
probe_sp: .quad 0
probe_flags: .quad 0
.section .rodata
.globl idtr
idtr: .word 256*16-1
      .quad idt
vectors:
.altmacro
.macro vector n
    .quad .Lvec\n
    .pushsection .text
/* Hardware entry n: CPU frame, optional error. No C arguments or result.
 * Normalize to vector,error,RIP,CS,RFLAGS,RSP,SS. Common path restores
 * all GPRs and flags by iretq. Hardware aligns the old stack to 16. */
.Lvec\n:
    .if !(\n==8 || (\n>=10 && \n<=14) || \n==17 || \n==21 || \n==29 || \n==30)
        pushq $0
    .endif
    pushq $\n
    jmp .Lcommon
    .popsection
.endm
.set vec,0
.rept 256
    vector %vec
    .set vec,vec+1
.endr
.noaltmacro

.text
/* Normalized interrupt entry, no C result. Preserve all 15 GPRs plus
 * CPU state. 22 qwords total, 16-aligned before call. IRQ0 sends EOI.
 * An interrupted export may only accumulate ticks and a pending bit. */
.Lcommon:
    /* AC can be set by user mode. Preserve the interrupted flags only
     * in the hardware frame. No handler inherits user access. */
    clac
    cld
    .irp reg,rax,rbx,rcx,rdx,rsi,rdi,rbp,r8,r9,r10,r11,r12,r13,r14,r15
        push %\reg
    .endr
    cmp $ap_stack,%rsp
    jb .Lbsp_event
    cmp $ap_top,%rsp
    jb ap_trap
.Lbsp_event:
    cmpq $32, 120(%rsp)
    jne .Lsync
    cmpq $-1, irq_ticks(%rip)
    je .Ltrap
    incq irq_ticks(%rip)
    /* Only the kernel STI/HLT pair in hold_ticks acknowledges IRQ0 after
     * its CLI. Leave the PIC in service across iretq, so a second timer
     * edge cannot interrupt that same wakeup before CLI executes. */
    cmpq $8, 144(%rsp)
    jne .Lack_timer
    cmpq $hold_wake, 136(%rsp)
    je .Ltimer_return
.Lack_timer:
    mov $0x20, %al
    out %al, $0x20
.Ltimer_return:
    cmpb $0, goose_active(%rip)
    je .Ldispatch
    movb $1, irq_pending(%rip)
    jmp .Lrestore
.Lsync:
    /* Never re-enter Goose or resume a faulting kernel instruction.
     * INT3 is the one expected boot probe. Double fault has its own IST. */
    cmpq $8, 120(%rsp)
    je .Ltrap
    cmpq $8, 144(%rsp)
    jne 1f
    cmpq $32, 120(%rsp)
    jae 1f
    cmpq $3, 120(%rsp)
    jne .Ltrap
    cmpq $.Lafter_probe, 136(%rsp)
    jne .Ltrap
1:
    cmpb $0, goose_active(%rip)
    jne .Ltrap
.Ldispatch:
    cmpb $0, app_running(%rip)
    jne app_trap
    mov %rsp, %rdi
    mov $22, %esi
    mov %rsp, %rdx
    mov irq_ticks(%rip), %rcx
    mov %cr2, %r8
    movb $1, goose_active(%rip)
    call avis_irq
    movb $0, goose_active(%rip)
    test %rax, %rax
    jz .Ltrap
    mov %rax, %rsp
.Lrestore:
/* Internal return. RSP%16=0, 22 saved words. Restore 15 GPRs and
 * RIP/CS/RFLAGS/RSP/SS from the selected frame via iretq. No C return. */
.globl irq_restore
irq_restore:
    .irp reg,r15,r14,r13,r12,r11,r10,r9,r8,rbp,rdi,rsi,rdx,rcx,rbx,rax
        pop %\reg
    .endr
    add $16, %rsp
    jmp irq_resume
.globl irq_resume
irq_resume:
    iretq
.Ltrap:
    mov $0xe100, %edi
    or 120(%rsp), %edi
    call stop_boot

/* SysV: EDI nonzero enables IRQ0, zero masks it. Void, leaf, RSP%16=8.
 * Preserve RBX/RBP/R12-R15/RSP. IF unchanged. Other IRQs remain masked. */
.globl timer_gate
.type timer_gate,@function
timer_gate:
    test %edi, %edi
    setz %al
    or $0xfe, %al
    out %al, $0x21
    ret
.size timer_gate,.-timer_gate

/* SysV leaf: no input/output. Preserve RBX/RBP/R12-R15/RSP.
 * RSP%16=8, IF=0. Install gates, IST1 for double faults, DPL3 only on 128. */
.globl idt_init
.type idt_init,@function
idt_init:
    lea idt(%rip), %rdi
    lea vectors(%rip), %rsi
    mov $256, %ecx
1:  lodsq
    mov %ax, (%rdi)
    movw $8, 2(%rdi)
    movw $0x8e00, 4(%rdi)
    shr $16, %rax
    mov %ax, 6(%rdi)
    shr $16, %rax
    mov %eax, 8(%rdi)
    add $16, %rdi
    loop 1b
    movb $1, idt+8*16+4(%rip)
    movb $0xee, idt+128*16+5(%rip)
    lidt idtr(%rip)
    movb $1,ap_idt_ready(%rip)
    ret
.size idt_init,.-idt_init

/* SysV: no arguments, EAX=0 or error. Preserve RBX/RBP/R12-R15/RSP.
 * Entry RSP%16=8, calls aligned. With IDT installed, remap PIC, program PIT.
 * IF clear at both boundaries. Exercise software trap and real IRQ0. */
.globl irq_probe
.type irq_probe,@function
irq_probe:
    .irp reg,rbx,rbp,r12,r13,r14,r15
        push %\reg
    .endr
    sub $8, %rsp
    mov %rsp, probe_sp(%rip)
    int3
.Lafter_probe:
    mov $0x11, %al
    out %al, $0x20
    out %al, $0xa0
    mov $32, %al
    out %al, $0x21
    mov $40, %al
    out %al, $0xa1
    mov $4, %al
    out %al, $0x21
    mov $2, %al
    out %al, $0xa1
    mov $1, %al
    out %al, $0x21
    out %al, $0xa1
    mov $255, %al
    out %al, $0xa1
    mov $0x34, %al                /* PIT channel 0, rate generator */
    out %al, $0x43
    mov $11932, %eax
    out %al, $0x40
    mov %ah, %al
    out %al, $0x40
    mov $1, %edi
    call timer_gate
.Ltick:
    .set tag,1
    .irp reg,rax,rbx,rcx,rdx,rsi,rdi,rbp,r8,r9,r10,r11,r12,r13,r14,r15
        mov $-tag, %\reg
        .set tag,tag+1
    .endr
    stc
    std
    sti
    hlt
    cli
    pushfq
    popq probe_flags(%rip)
    cld
    cmp probe_sp(%rip), %rsp
    jne .Lbad
    .set tag,1
    .irp reg,rax,rbx,rcx,rdx,rsi,rdi,rbp,r8,r9,r10,r11,r12,r13,r14,r15
        cmp $-tag, %\reg
        jne .Lbad
        .set tag,tag+1
    .endr
    andq $0x401, probe_flags(%rip)
    cmpq $0x401, probe_flags(%rip)
    jne .Lbad
    cmpq $4, irq_ticks(%rip)
    jb .Ltick
    xor %edi, %edi
    call timer_gate
    /* IF stays enabled across two observable channel-0 reloads. */
    mov $2, %ecx
    mov $65535, %edx
    sti
2:  xor %eax, %eax
    out %al, $0x43
    in $0x40, %al
    mov %al, %ah
    in $0x40, %al
    xchg %ah, %al
    cmp %edx, %eax
    mov %eax, %edx
    jbe 2b
    loop 2b
    cli
    cmpq $4, irq_ticks(%rip)
    jne .Lbad
    movb $1, goose_active(%rip)
    call avis_masked
    movb $0, goose_active(%rip)
    add $8, %rsp
    .irp reg,r15,r14,r13,r12,rbp,rbx
        pop %\reg
    .endr
    ret
.Lbad:
    mov $0xe102, %edi
    call stop_boot
.size irq_probe,.-irq_probe
.section .note.GNU-stack,"",@progbits
