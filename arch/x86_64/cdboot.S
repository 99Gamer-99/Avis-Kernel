/* El Torito no-emulation BIOS entry. DL = boot drive. Read a bounded
 * contiguous extent to 0x10000. No services or stack survive the handoff. */
.code16
.globl _start
_start:
    cli
    ljmp $0,$real
real:
    xor %ax,%ax
    mov %ax,%ds
    mov %ax,%es
    mov %ax,%ss
    mov $0x7c00,%sp
    cld
    sti
#ifdef AVIS_SYSTEM
    cmp $0x80,%dl
    jne fail
#endif
    mov %dl,drive
    mov $0x5000,%di
    xor %ebx,%ebx
map:
    cmp $0x5fe0,%di
    ja fail
    movl $20,(%di)
    add $4,%di
    mov $0xe820,%eax
    mov $0x534d4150,%edx
    mov $20,%ecx
    int $0x15
    jc fail
    cmp $0x534d4150,%eax
    jne fail
    cmp $20,%cx
    jne fail
    add $20,%di
    test %ebx,%ebx
    jnz map
    sub $0x5000,%di
    mov %di,map_size
#ifdef AVIS_SYSTEM
    cmpl $768,count
#else
    cmpl $192,count
#endif
    ja fail
    cmpl $0,count
    je fail
read:
    mov drive,%dl
    mov $dap,%si
    mov $0x42,%ah
    int $0x13
    jc fail
#ifdef AVIS_SYSTEM
    addw $32,dap+6
#else
    addw $128,dap+6
#endif
    incl dap+8
    decl count
    jnz read
    cli
    in $0x92,%al
    or $2,%al
    and $0xfe,%al
    out %al,$0x92
    lgdt gdtr
    mov %cr0,%eax
    or $1,%eax
    mov %eax,%cr0
    ljmpl $8,$protected
fail:
    cli
    hlt
    jmp fail
.code32
protected:
    mov $16,%ax
    mov %ax,%ds
    mov %ax,%ss
    mov %ax,%es
    cld
    mov $0x10000,%esi
    mov $0x100000,%edi
    mov load_bytes,%ecx
    rep movsb
    mov end_bss,%ecx
    sub %edi,%ecx
    xor %eax,%eax
    rep stosb
    mov module_src,%esi
    mov $0x200000,%edi
    mov module_len,%ecx
    rep movsb
    mov %edi,module_end
    mov $info,%ebx
    mov $0x2badb002,%eax
    jmp *entry
.balign 8
gdt: .quad 0,0x00cf9a000000ffff,0x00cf92000000ffff
gdtr: .word 23
    .long gdt
drive: .byte 0
.balign 4
dap: .byte 16,0
    .word 1,0,0x1000
#ifdef AVIS_SYSTEM
    .quad 2
#else
    .quad 24
#endif
info: .long 0x4c,0,0,0,cmd,1,module,0,0,0,0
map_size: .long 0,0x5000,0,0,0,0
module: .long 0x200000
module_end: .long 0,prog,0
#ifdef AVIS_SYSTEM
cmd: .asciz "avis-kernel avis-run console disk"
prog: .asciz "avis-sh"
#elif defined(AVIS_CONSOLE)
cmd: .asciz "avis-kernel avis-run console live"
prog: .asciz "avis-sh"
#else
cmd: .asciz "avis-kernel avis-run"
prog: .asciz "hello-static"
#endif
.org 480
count: .long 0
load_bytes: .long 0
end_bss: .long 0
entry: .long 0
module_src: .long 0
module_len: .long 0
.org 510
.word 0xaa55
