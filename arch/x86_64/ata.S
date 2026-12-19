/* Primary master, IDENTIFY-bounded LBA28 window. SysV AMD64, RDI is
 * a supervisor buffer of RCX sectors, RSI 0 read / 1 write, RDX LBA. RAX 0/-EIO.
 * No stack or callee-saved registers used. Poll alternate status for 400ns.
 * The caller only selects this path with the explicit disk boot option. */
.text
.macro wait_for value
    mov $500000,%ecx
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
.text
.globl ata_identify
.type ata_identify,@function
ata_identify:
    movq $0,ata_limit(%rip)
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
1:  outb %al,%dx
2:  settle
    wait_for 0x48
    mov $0x1f0,%dx
    /* PIIX IDE dword PIO, still exactly 512 bytes per DRQ. */
    mov $128,%ecx
    test %r8,%r8
    jnz 3f
    rep insl
    jmp 4f
3:  rep outsl
4:  dec %r9d
    jnz 2b
    settle
    wait_for 0x40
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
