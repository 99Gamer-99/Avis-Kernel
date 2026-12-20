.bss
.balign 16
.globl irq_history
irq_history: .skip 6*176
.text
/* SysV leaf: RDI slot 0/1, RAX fresh frame. Preserve RBX/RBP/R12-R15/RSP.
 * Entry RSP%16=8. Initialize one guarded stack for interrupt return. */
.globl seed_irq
.type seed_irq,@function
seed_irq:
    mov %rdi, %rax
    shl $14, %rax
    add $irq_stacks, %rax
    movq $0x5a5a, (%rax)
    add $8192-176, %rax
    lea 0xa0(%rdi), %rdx
    mov %rdx, (%rax)
    movq $irq_thread, 136(%rax)
    movq $8, 144(%rax)
    movq $0x202, 152(%rax)
    lea 176(%rax), %rdx
    mov %rdx, 160(%rax)
    movq $16, 168(%rax)
    ret
.size seed_irq,.-seed_irq

/* Hardware task, no call or return, aligned top. R15=slot tag, R12/R13
 * start at zero and stay in lockstep. No yields, calls or shared writes.
 * A lost tick eventually hits the finite instruction budget. */
.globl irq_thread, irq_thread_end
.type irq_thread,@function
irq_thread:
    inc %r12
    inc %r13
    cmp %r12, %r13
    jne 1f
    cmp $0x10000000, %r12
    jb irq_thread
irq_thread_end:
1:  cli
    mov $0xe202, %edi
    call stop_boot
.size irq_thread,.-irq_thread

/* SysV leaf: RDI index 0..5, RSI:RDX 22-word frame, void.
 * Entry RSP%16=8. Preserve RBX/RBP/R12-R15/RSP. Append to audit buffer. */
.globl record_frame
.type record_frame,@function
record_frame:
    imul $176, %rdi, %rdi
    add $irq_history, %rdi
    mov %rdx, %rcx
    rep movsq
    ret
.size record_frame,.-record_frame

/* SysV leaf: no args, RAX=ticks. Preserve RBX/RBP/R12-R15/RSP.
 * Entry RSP%16=8. Wait for two real IRQs inside a marked Goose export. */
.globl hold_ticks
.type hold_ticks,@function
hold_ticks:
    cli
    /* The deferred syscall probe has already put the window length in RCX. */
    pushq %rcx
    mov $2, %ecx
1:  mov irq_ticks(%rip), %rax
    sti
    hlt
.globl hold_wake
hold_wake:
    cli
    /* The IRQ handler left IRQ0 in service for this return address only. */
    mov $0x20, %al
    out %al, $0x20
    loop 1b
    popq %rcx
    mov irq_ticks(%rip), %rax
    ret
.size hold_ticks,.-hold_ticks

/* SysV: no args, EAX=0 or error. Preserve RBX/RBP/R12-R15/RSP.
 * Entry RSP%16=8, aligned calls. Consume one coalesced request only after
 * avis_busy returns. INT 48 saves this host continuation with IF clear. */
.globl preempt_probe
.type preempt_probe,@function
preempt_probe:
    sub $8, %rsp
    mov $1, %edi
    call timer_gate
    movb $1, goose_active(%rip)
    call avis_busy
    movb $0, goose_active(%rip)
    test %eax, %eax
    jne 1f
    cmpb $1, irq_pending(%rip)
    jne 1f
    movb $0, irq_pending(%rip)
    int $48
    xor %edi, %edi
    call timer_gate
    /* Goose checks the exact tick on every dispatch. Six productive
     * slices may each have one preceding IRQ with no progress. */
    cmpq $12, irq_ticks(%rip)
    jb 1f
    cmpq $18, irq_ticks(%rip)
    ja 1f
    cmpq $0x5a5a, irq_stacks(%rip)
    jne 1f
    cmpq $0x5a5a, irq_stacks+16384(%rip)
    jne 1f
    xor %eax, %eax
    add $8, %rsp
    ret
1:  mov $0xe203, %edi
    call stop_boot
.size preempt_probe,.-preempt_probe
.section .note.GNU-stack,"",@progbits
