/* Multiboot v1, flat 32-bit segments, no stack. The loader reserves the
 * entire slide range. Only this first page runs at the link address.
 * EBX=information block, EAX=magic. Do not consult the boot command line. */
.section .text.start,"ax"
.code32
.global relocate, slide_failed, slide_bad
.type relocate,@function
relocate:
    cli
    cld
    mov %eax,%ebp
    mov %ebx,%esi
    mov $1,%eax
    cpuid
    mov %esi,%ebx
    test $0x40000000,%ecx
    jz .Lno_rng
.macro random_word
    mov $11,%ecx
1:  rdrand %eax
    jc 2f
    loop 1b
    jmp .Lno_rng
2:  test %eax,%eax
    jz .Lno_rng
    cmp $-1,%eax
    je .Lno_rng
.endm
    random_word
    mov %eax,%edi
    random_word
    cmp %edi,%eax
    je .Lno_rng
    and $63,%eax
    inc %eax
    shl $12,%eax
    mov %eax,%edx
    /* Move backwards. The lowest destination is above this routine. */
    mov $load_end-1,%esi
    lea (%esi,%edx),%edi
    mov $load_end,%ecx
    sub $image_start,%ecx
    std
    rep movsb
    cld
    /* The copied header need not be parsed to find the relocation list.
     * Entries are absolute 32-bit sites inside the linked, loaded region.
     * Every 64-bit site is checked to fit in the low word at build time. */
    lea slide_table(%edx),%esi
    lodsl
    test %eax,%eax
    jz .Lbad
    cmp $1023,%eax
    ja .Lbad
    mov %eax,%ecx
    xor %edi,%edi
.Lfix:
    lodsl
    cmp $_start,%eax
    jb .Lbad
    cmp $load_end-4,%eax
    ja .Lbad
    cmp %edi,%eax
    jb .Lbad
    lea 4(%eax),%edi
    add %edx,(%edx,%eax)
    loop .Lfix
    lea _start(%edx),%edi
    mov %ebp,%eax
    jmp *%edi
.Lno_rng:
    mov $0xe402,%eax
slide_failed:
    hlt
    jmp slide_failed
.Lbad:
    mov $0xe403,%eax
slide_bad:
    hlt
    jmp slide_bad
.size relocate,.-relocate

.section .rodata.slide,"a"
.balign 4
.globl slide_table
slide_table:
    .skip 4096
.section .note.GNU-stack,"",@progbits
