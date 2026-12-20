/* QEMU PC only, BSP ID 0 and AP ID 1, xAPIC, fixed Multiboot image.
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
    jne .Lsingle
    mov $0x1b,%ecx
    rdmsr
    test %edx,%edx
    jnz .Lsingle
    cmp $0xfee00900,%eax
    jne .Lsingle
    cmpq $0,pd+510*8(%rip)
    jne .Lduo_bad
    cmpq $0,scratch_pt(%rip)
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
    mov %rax,scratch_pt(%rip)
    movq $scratch_pt+3,pd+510*8(%rip)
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
6:  mov %r8d,APIC+0xf0
    movq $0,pd+510*8(%rip)
    movq $0,scratch_pt(%rip)
    invlpg APIC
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

/* The AP never enters Goose. It has no scheduler, stack, device IRQs or
 * allocator of its own. It reads only the upper half of the frame map. */
.code16
.Lsipi:
    cli
    cld
    mov %cs,%ax
    mov %ax,%ds
    lgdtl .Lap_ptr-.Lsipi
    mov %cr4,%eax
    or $0x300020,%eax
    mov %eax,%cr4
    mov $pml4,%eax
    mov %eax,%cr3
    mov $0xc0000080,%ecx
    rdmsr
    or $0x900,%eax
    wrmsr
    mov %cr0,%eax
    or $0x80010001,%eax
    mov %eax,%cr0
    ljmpl $8,$.Lap_worker
.Lap_ptr: .word 23
    .long .Lap_gdt
.Lsipi_end:
.balign 8
.Lap_gdt: .quad 0,0x00af9b000000ffff,0x00cf93000000ffff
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
    movl $1,.Ldone_ap(%rip)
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
