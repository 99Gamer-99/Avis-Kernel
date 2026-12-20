.file "ata-window.S"
/* Native unit test. Assemble the actual polling and transfer loops with
 * port instructions replaced by a frozen PIT and a deterministic drive.
 * No disk or port access. R12D counts busy responses, R13D is the final
 * busy interval, R14D counts complete sectors and EBX tracks a command. */
.macro out src,port
.endm
.macro in port,dst
    xor %al,%al
.endm
.macro outb src,port
    cmp $0x1f7,%dx
    jne .Lout\@
    xor %ebx,%ebx
    cmp $0xe7,%al
    je .Lout\@
    cmpb $1,expect_block(%rip)
    jne .Llegacy\@
    cmp $0xc4,%al
    je .Lreadop\@
    cmp $0xc5,%al
    jne .Lfail
    test %r8,%r8
    jz .Lfail
    jmp .Lbegin\@
.Lreadop\@:
    test %r8,%r8
    jnz .Lfail
    jmp .Lbegin\@
.Llegacy\@:
    cmp $0x20,%al
    je .Lbegin\@
    cmp $0x30,%al
    jne .Lfail
.Lbegin\@:
    mov $1,%ebx
    mov $1048575,%r12d
.Lout\@:
.endm
.macro inb port,dst
    mov $0x40,%al
    cmp $0x1f7,%dx
    jne .Lin\@
    test %ebx,%ebx
    jz .Lin\@
    test %r12d,%r12d
    jz .Ldone\@
    dec %r12d
    mov $0x80,%al
    jmp .Lin\@
.Ldone\@:
    test %r9d,%r9d
    jz .Lin\@
    mov $0x48,%al
.Lin\@:
.endm
.macro rep op
    .ifnc \op,insw
    cmpb $1,expect_block(%rip)
    je .Lgroup\@
    cmp $128,%rcx
    jne .Lfail
    .ifc \op,insl
    test %r8,%r8
    jnz .Lfail
    add $512,%rdi
    .else
    test %r8,%r8
    jz .Lfail
    add $512,%rsi
    .endif
    inc %r14d
    xor %ecx,%ecx
    mov $1048575,%r12d
    cmp $1,%r9d
    cmove %r13d,%r12d
    jmp .Lcopied\@
.Lgroup\@:
    cmp $2048,%rcx
    jne .Lfail
    .ifc \op,insl
    test %r8,%r8
    jnz .Lfail
    add $8192,%rdi
    .else
    test %r8,%r8
    jz .Lfail
    add $8192,%rsi
    .endif
    add $16,%r14d
    xor %ecx,%ecx
    mov $1048575,%r12d
    cmp $16,%r9d
    cmove %r13d,%r12d
.Lcopied\@:
    .endif
.endm
#include "../arch/x86_64/ata.S"
.text
.macro transfer sectors,write,tail,expected
    inc %r15d
    xor %ebx,%ebx
    xor %r14d,%r14d
    mov $\tail,%r13d
    mov $0x1000000,%rdi
    mov $\write,%esi
    xor %edx,%edx
    mov $\sectors,%ecx
    call ata_io
    cmp $\expected,%rax
    jne .Lfail
    cmp $\sectors,%r14d
    jne .Lfail
    .if \write
    cmp $(0x1000000+512*\sectors),%rsi
    .else
    cmp $(0x1000000+512*\sectors),%rdi
    .endif
    jne .Lfail
    .if \expected
    test %rcx,%rcx
    jnz .Lfail
    .endif
.endm
.bss
expect_block: .byte 0
.text
.globl _start
_start:
    movq $256,ata_limit(%rip)
    xor %r15d,%r15d
    .irp write,0,1
    /* 8 * 1048575 + 7 = 8388607 busy responses. One more must fail. */
    transfer 8,\write,7,0
    transfer 8,\write,8,-5
    transfer 7,\write,8,0
    transfer 9,\write,7,0
    transfer 16,\write,8,-5
    transfer 16,\write,7,0
    .endr
    movb $1,ata_multiple(%rip)
    .irp write,0,1
    movb $0,expect_block(%rip)
    transfer 15,\write,7,0
    transfer 17,\write,7,0
    movb $1,expect_block(%rip)
    transfer 16,\write,7340032,0
    transfer 16,\write,7340033,-5
    transfer 32,\write,7340032,0
    transfer 128,\write,7340033,-5
    .endr
    xor %r15d,%r15d
.Lfail:
    mov %r15d,%edi
    mov $60,%eax
    syscall
