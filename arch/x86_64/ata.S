/* Primary master, IDENTIFY-bounded LBA28 window. SysV AMD64, RDI is
 * a supervisor buffer of RCX sectors, RSI 0 read / 1 write, RDX LBA. RAX 0/-EIO.
 * No stack or callee-saved registers used. Poll alternate status for 400ns.
 * The caller only selects this path with the explicit disk boot option. */
.text
.macro poll_budget
    mov $8388608,%ecx
.endm
.macro wait_for value, fresh=1
    /* PIT channel 0 reloads at 100 Hz even with IRQ0 masked.
     * R11D holds the remaining reloads above the previous latched count.
     * Start above the divisor so the first sample cannot count as a wrap.
     * The independent poll cap also bounds a missing or frozen timer. */
#ifdef AVIS_SYSTEM_HD
    /* A synchronous IDE flush or DRQ can span host scheduling
     * quanta on a contended TCG vCPU. Allow 24 PIT reloads per wait.
     * The tighter independent poll limit still applies across the batch. */
    mov $((24 << 16) | 0xffff),%r11d
#else
    mov $((4 << 16) | 0xffff),%r11d
#endif
    .if \fresh
    poll_budget
    .endif
.Lpoll\@:
    inb %dx,%al
    test $0x80,%al
    jnz .Lmore\@
    test $0x21,%al
    jnz .Lerror
    and $0x48,%al
    cmp $\value,%al
    je .Lready\@
.Lmore\@:
    test $255,%ecx
    jnz .Lnext\@
    xor %eax,%eax
    out %al,$0x43
    in $0x40,%al
    mov %al,%ah
    in $0x40,%al
    xchg %ah,%al
    cmp %r11w,%ax
    jbe .Lsave\@
    sub $0x10000,%r11d
    cmp $0x10000,%r11d
    jb .Lerror
.Lsave\@:
    mov %ax,%r11w
.Lnext\@:
    loop .Lpoll\@
    jmp .Lerror
.Lready\@:
.endm
.macro settle
    mov $0x3f6,%dx
    .rept 4
        inb %dx,%al
    .endr
    mov $0x1f7,%dx
.endm
/* SysV leaf: RDI = 512-byte scratch sector. RAX = LBA28 sectors
 * or -EIO. Reject wider devices instead of wrapping the second bank. */
.bss
.balign 8
ata_limit: .quad 0
ata_multiple: .byte 0
.text
.globl ata_identify
.type ata_identify,@function
ata_identify:
    movq $0,ata_limit(%rip)
    movb $0,ata_multiple(%rip)
    mov %rdi,%r8
    mov $0x3f6,%dx
    mov $2,%al
    outb %al,%dx
    mov $0x1f6,%dx
    mov $0xa0,%al
    outb %al,%dx
    settle
    wait_for 0x40
    mov $0x1f2,%dx
    xor %eax,%eax
    .rept 4
        outb %al,%dx
        inc %edx
    .endr
    mov $0x1f7,%dx
    mov $0xec,%al
    outb %al,%dx
    settle
    wait_for 0x48
    mov $0x1f0,%dx
    mov $256,%ecx
    rep insw
    settle
    wait_for 0x40
    testw $0x200,98(%r8)
    jz .Lerror
    /* A valid word 106 with bit 12 set specifies a longer sector. */
    movzwl 212(%r8),%eax
    and $0xd000,%eax
    cmp $0x5000,%eax
    je .Lerror
    mov 120(%r8),%eax
    cmp $8,%eax
    jb .Lerror
    cmp $0x0fffffff,%eax
    ja .Lerror
    testw $0x400,166(%r8)
    jz 6f
    cmp 200(%r8),%rax
    jne .Lerror
6:  mov %rax,ata_limit(%rip)
    /* Only use the already enabled 16-sector mode. Do not reconfigure
     * a drive. The small/legacy formats keep their per-sector transfers. */
    cmp $578,%rax
    jbe .Lidentified
    cmpb $16,94(%r8)
    jb .Lidentified
    cmpw $0x0110,118(%r8)
    sete ata_multiple(%rip)
.Lidentified:
    ret
.size ata_identify,.-ata_identify

.globl ata_io
.type ata_io,@function
ata_io:
    test %rcx,%rcx
    jz .Lerror
    cmp $255,%rcx
    ja .Lerror
    cmp ata_limit(%rip),%rdx
    ja .Lerror
    lea (%rdx,%rcx),%rax
    cmp ata_limit(%rip),%rax
    ja .Lerror
    mov %rdx,%r10
    mov %rcx,%r9
    mov %rsi,%r8
    mov %rdi,%rsi
    mov $0x3f6,%dx
    mov $2,%al
    outb %al,%dx
    mov $0x1f6,%dx
    mov %r10d,%eax
    shr $24,%eax
    or $0xe0,%al
    outb %al,%dx
    settle
    wait_for 0x40
    mov $0x1f2,%dx
    mov %r9b,%al
    outb %al,%dx
    mov %r10d,%eax
    .rept 3
        inc %edx
        outb %al,%dx
        shr $8,%eax
    .endr
    mov $0x1f7,%dx
    mov $0x20,%al
    test %r8,%r8
    jz 1f
    mov $0x30,%al
1:  cmpb $1,ata_multiple(%rip)
    jne .Lsend
    test $15,%r9b
    jnz .Lsend
    /* Port registers already contain the full LBA28. Bit 31 is local. */
    bts $31,%r10d
    mov $0xc4,%al
    test %r8,%r8
    jz .Lsend
    mov $0xc5,%al
.Lsend:
    outb %al,%dx
    /* Bound busy polling across up to 4 KiB of PIO, not just one DRQ.
     * Each wait still gets its own PIT deadline. Keep the unused string
     * pointer as the remaining poll budget across REP. */
6:  poll_budget
2:  settle
    wait_for 0x48, 0
    mov $0x1f0,%dx
    test %r8,%r8
    cmovz %rcx,%rsi
    cmovnz %rcx,%rdi
    test %r10d,%r10d
    js .Lmultiple
    mov $128,%ecx
    jmp .Ltransfer
.Lmultiple:
    mov $2048,%ecx
.Ltransfer:
    test %r8,%r8
    jnz 3f
    rep insl
    mov %esi,%ecx
    jmp 4f
3:  rep outsl
    mov %edi,%ecx
4:  test %r10d,%r10d
    jns .Lsingle
    /* One readiness deadline covers the entire 8 KiB block. */
    sub $16,%r9d
    jz 7f
    jmp 6b
.Lsingle:
    dec %r9d
    jz 7f
    test $7,%r9b
    jnz 2b
    jmp 6b
7:  settle
    wait_for 0x40, 0
    test %r8,%r8
    jz 5f
    mov $0xe7,%al
    outb %al,%dx
    settle
    wait_for 0x40
5:  xor %eax,%eax
    ret
.Lerror:
    mov $-5,%rax
    ret
.size ata_io,.-ata_io
.section .note.GNU-stack,"",@progbits
