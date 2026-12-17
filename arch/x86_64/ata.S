/* Primary master, bounded LBA28 window (two AD02 banks). SysV AMD64, RDI is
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
.globl ata_io
.type ata_io,@function
ata_io:
    test %rcx,%rcx
    jz .Lerror
    cmp $255,%rcx
    ja .Lerror
    cmp $578,%rdx
    ja .Lerror
    lea (%rdx,%rcx),%rax
    cmp $578,%rax
    ja .Lerror
    mov %rdx,%r10
    mov %rcx,%r9
    mov %rsi,%r8
    mov %rdi,%rsi
    mov $0x3f6,%dx
    mov $2,%al
    outb %al,%dx
    mov $0x1f6,%dx
    mov $0xe0,%al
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
    mov $256,%ecx
    test %r8,%r8
    jnz 3f
    rep insw
    jmp 4f
3:  rep outsw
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
