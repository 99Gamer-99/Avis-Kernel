/* QEMU PC only, BSP ID 0 and AP ID 1, xAPIC, low-memory SIPI trampoline.
 * RDI = length of the sealed one-byte-per-frame state map. Interrupts
 * masked. No process or allocator runs before the worker acknowledges.
 * Return -1 for UP, -2 for failure, otherwise the combined page count. */
.set AP_START,0x8000
.set APIC,0x3fc00000
duo_count:
    push %rbx
    mov $1,%eax
    cpuid
    test $0x80000000,%ecx
    jz .Lsingle
    test $0x200,%edx
    jz .Lsingle
    shr $16,%ebx
    cmp $2,%ebx
    jb .Lsingle
    mov $0x1b,%ecx
    rdmsr
    test %edx,%edx
    jnz .Lsingle
    cmp $0xfee00900,%eax
    jne .Lsingle
    cmpq $0,pd+510*8(%rip)
    jne .Lduo_bad
    cmpq $0,.Lapic_pt(%rip)
    jne .Lduo_bad
    mov %edi,.Llimit(%rip)
    /* Never overwrite firmware data or a nonempty loader page. */
    xor %eax,%eax
    mov $AP_START,%edi
    mov $512,%ecx
    repe scasq
    jne .Lduo_bad
    mov $AP_START,%edi
    lea .Lsipi(%rip),%rsi
    mov $(.Lsipi_end-.Lsipi),%ecx
    rep movsb
    movq $(AP_START+1),kernel_pt+8*8(%rip)
    invlpg AP_START
    /* One UC, supervisor RW/NX MMIO page, never a large RAM mapping. */
    movabs $0x80000000fee0001b,%rax
    mov %rax,.Lapic_pt(%rip)
    movq $.Lapic_pt+3,pd+510*8(%rip)
    invlpg APIC
    cmpl $0,APIC+0x20
    jne .Lduo_bad
    mov APIC+0xf0,%r8d
    mov %r8d,%eax
    or $0x1ff,%eax
    mov %eax,APIC+0xf0
    mov $0x4500,%eax
    call .Lsend
    /* PIT channel 2 one-shot, at least 10 ms between INIT and SIPI. */
    in $0x61,%al
    mov %al,%r9b
    and $0xfc,%al
    out %al,$0x61
    mov $0xb0,%al
    out %al,$0x43
    mov $12000,%eax
    out %al,$0x42
    mov %ah,%al
    out %al,$0x42
    mov %r9b,%al
    and $0xfc,%al
    or $1,%al
    out %al,$0x61
    mov $1000000,%ecx
1:  in $0x61,%al
    test $32,%al
    jnz 2f
    loop 1b
    jmp .Lduo_bad
2:  mov %r9b,%al
    out %al,$0x61
    mov $0x4608,%eax
    call .Lsend
    mov $5000000,%ecx
3:  cmpl $1,.Lready(%rip)
    je 4f
    pause
    loop 3b
    jmp .Lduo_bad
4:  mov .Llimit(%rip),%ecx
    shr $1,%ecx
    mov $page_state,%edi
    xor %edx,%edx
    movl $1,.Lgo(%rip)
.Lfirst:
    cmpb $1,(%rdi)
    sete %al
    movzbl %al,%eax
    add %eax,%edx
    inc %rdi
    dec %ecx
    jnz .Lfirst
    lock add %edx,.Lpages(%rip)
    mov $10000000,%ecx
5:  cmpl $1,.Ldone_ap(%rip)
    je 6f
    pause
    loop 5b
    jmp .Lduo_bad
6:  /* Keep the supervisor-only UC mapping for dispatch IPIs. */
    movabs $0x8000000000008003,%rax
    mov %rax,kernel_pt+8*8(%rip)
    invlpg AP_START
    mov $AP_START,%edi
    mov $512,%ecx
    xor %eax,%eax
    rep stosq
    mov .Lpages(%rip),%eax
    pop %rbx
    ret
.Lsingle:
    mov $-1,%rax
    pop %rbx
    ret
.Lduo_bad:
    mov $-2,%rax
    pop %rbx
    ret
.Lsend:
    movl $0x01000000,APIC+0x310
    mov %eax,APIC+0x300
    mov $100000,%ecx
7:  testl $0x1000,APIC+0x300
    jz 8f
    pause
    loop 7b
    add $8,%rsp
    jmp .Lduo_bad
8:  ret
.size duo_count,.-duo_count

/* After the boot count, the AP runs user code on its own stack and TSS.
 * Only the BSP enters Goose or changes shared mappings. */
.code16
.Lsipi:
    cli
    cld
    mov %cs,%ax
    mov %ax,%ds
    lgdtl .Lap_ptr-.Lsipi
    mov %cr4,%eax
    or $0x300620,%eax
    mov %eax,%cr4
    mov $pml4,%eax
    mov %eax,%cr3
    mov $0xc0000080,%ecx
    rdmsr
    or $0x901,%eax
    wrmsr
    mov %cr0,%eax
    and $-13,%eax
    or $0x80010023,%eax
    mov %eax,%cr0
    ljmpl $8,$.Lap_worker
.Lap_ptr: .word 55
    .long .Lap_gdt
.Lsipi_end:
.data
.balign 8
.Lap_gdt: .quad 0,0x00af9b000000ffff,0x00cf93000000ffff
    .quad 0x00cff3000000ffff,0x00affb000000ffff
.Lap_desc: .quad 0x0000890000000067,0
.text
.code64
.Lap_worker:
    mov $16,%ax
    mov %ax,%ds
    mov %ax,%es
    mov %ax,%ss
    mov $1,%eax
    cpuid
    shr $24,%ebx
    cmp $1,%ebx
    jne .Lpark
    mov .Llimit(%rip),%ecx
    mov %ecx,%edi
    shr $1,%edi
    sub %edi,%ecx
    add $page_state,%edi
    xor %edx,%edx
    movl $1,.Lready(%rip)
9:  pause
    cmpl $1,.Lgo(%rip)
    jne 9b
.Lsecond:
    cmpb $1,(%rdi)
    sete %al
    movzbl %al,%eax
    add %eax,%edx
    inc %rdi
    dec %ecx
    jnz .Lsecond
    lock add %edx,.Lpages(%rip)
    mov $ap_top,%esp
    movq $ap_top,.Lap_tss+4(%rip)
    movq $ap_stack+4096,.Lap_tss+36(%rip)
    movw $104,.Lap_tss+102(%rip)
    mov $.Lap_tss,%eax
    mov %ax,.Lap_desc+2(%rip)
    shr $16,%eax
    mov %al,.Lap_desc+4(%rip)
    mov %ah,.Lap_desc+7(%rip)
    mov $40,%ax
    ltr %ax
    mov $0xc0000081,%ecx
    xor %eax,%eax
    mov $0x00100008,%edx
    wrmsr
    inc %ecx
    mov $.Lap_syscall,%eax
    xor %edx,%edx
    wrmsr
    mov $0xc0000084,%ecx
    mov $0x47700,%eax
    wrmsr
    movl $0x10000,APIC+0x350
    movl $0x10000,APIC+0x360
    movl $0x1ff,APIC+0xf0
    movl $1,.Ldone_ap(%rip)
.Lwait_idt:
    pause
    cmpb $0,ap_idt_ready(%rip)
    je .Lwait_idt
    lidt idtr(%rip)
    jmp .Lidle
.Lpark:
    cli
    hlt
    jmp .Lpark
.bss
.balign 64
.Llimit: .long 0
.Lready: .long 0
.Lgo: .long 0
.Ldone_ap: .long 0
.Lpages: .long 0
.text

/* Single producer and consumer. A non-null job gives the AP exclusive
 * access to one saved user context. Never hold this lease across a BSP
 * syscall, page-table edit, task switch, device access or reclamation. */
.bss
.balign 4096
.Lapic_pt: .skip 4096
.globl ap_stack,ap_top,ap_idt_ready,ap_online
ap_stack: .skip 12288
ap_top:
.Lap_tss: .skip 104
.balign 64
.Ljob: .quad 0
.Luser_sp: .quad 0
.Lstop: .long 0
.Lstarted: .long 0
ap_idt_ready: .byte 0
.set ap_online,.Ldone_ap
.text
.globl ap_dispatch,ap_join,ap_available
ap_available:
    mov ap_online(%rip),%eax
    ret
ap_dispatch:
    movl $0,.Lstop(%rip)
    movl $0,.Lstarted(%rip)
    xchg %rdi,.Ljob(%rip)
    call .Lkick
1:  cmpl $0,.Lstarted(%rip)
    jne 2f
    pause
    jmp 1b
2:  ret
.Lkick:
    movl $0x01000000,APIC+0x310
    movl $241,APIC+0x300
1:  testl $0x1000,APIC+0x300
    jz 2f
    pause
    jmp 1b
2:  ret

ap_join:
    /* Let short compute bursts reach the next syscall without an IPI.
     * The bound is independent of a cooperative user-space yield. */
    mov $128,%ecx
1:  cmpq $0,.Ljob(%rip)
    je 3f
    pause
    loop 1b
    movl $1,.Lstop(%rip)
    call .Lkick
2:  cmpq $0,.Ljob(%rip)
    je 3f
    pause
    jmp 2b
3:  ret

.Lidle:
    mov $ap_top,%esp
    sti
    hlt
    cli
    /* Only consume work after the kick has been acknowledged. */
    mov .Ljob(%rip),%rbx
    test %rbx,%rbx
    jz .Lidle
    mov $pml4,%eax
    mov %rax,%cr3
    mov 8(%rbx),%rdi
    call app_set_fs
    fxrstor64 304(%rbx)
    lea 128(%rbx),%rsi
    sub $176,%rsp
    mov %rsp,%rdi
    mov $22,%ecx
    rep movsq
    mov app_root(%rip),%rax
    mov %rax,%cr3
    movl $1,.Lstarted(%rip)
    jmp irq_restore

.Lap_syscall:
    mov %rsp,.Luser_sp(%rip)
    mov $ap_top,%esp
    pushq $0x1b
    pushq .Luser_sp(%rip)
    push %r11
    pushq $0x23
    push %rcx
    pushq $0
    /* BSP tail-dispatches this exact frame, without refetching user code. */
    pushq $257
    .irp reg,rax,rbx,rcx,rdx,rsi,rdi,rbp,r8,r9,r10,r11,r12,r13,r14,r15
        push %\reg
    .endr
.globl ap_trap
ap_trap:
    mov $pml4,%eax
    mov %rax,%cr3
    cmpq $241,120(%rsp)
    jne 1f
    movl $0,APIC+0xb0
    cmpq $8,144(%rsp)
    je irq_restore
    cmpl $0,.Lstop(%rip)
    jne 1f
    mov app_root(%rip),%rax
    mov %rax,%cr3
    jmp irq_restore
1:  cmpq $8,144(%rsp)
    je .Lpark
    mov .Ljob(%rip),%rbx
    fxsave64 304(%rbx)
    mov %rsp,%rsi
    lea 128(%rbx),%rdi
    mov $22,%ecx
    rep movsq
    xor %edi,%edi
    call app_set_fs
    xor %eax,%eax
    xchg %rax,.Ljob(%rip)
    jmp .Lidle
