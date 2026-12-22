/* Avis-only x86-64 guest. Exit code identifies the first failed check.
 * A child prints 'P' only after it has observed SIGTERM pending, then
 * unblocks it. The parent must observe a signal, not exit(15). */
.section .rodata
.balign 8
ignore: .quad 1,0,0,0
normal: .quad 0,0,0,0
custom: .quad _start,0,0,0
mask:   .quad 0x44100  /* TERM, KILL, STOP */
term:   .quad 0x4000
action: .quad handler,0x04000004,restorer,0
bad_pc: .quad area,0x04000004,restorer,0
bad_ret: .quad handler,0x04000004,area,0
.balign 32
cs: .quad 0,seq_start,seq_after-seq_start,seq_abort
marker: .ascii "P"
.bss
.balign 4096
area: .skip 4096
.set tail, area+4088
.text
.globl _start
.macro check step,n,a,b,c,d,expected
    mov $\step,%ebx
    mov $\n,%eax
    mov $\a,%rdi
    mov $\b,%rsi
    mov $\c,%rdx
    mov $\d,%r10
    syscall
    cmp $\expected,%rax
    jne fail
.endm
_start:
    /* The descriptor must redirect to the signature-checked abort PC
     * on preemption. No schedule point can commit the infinite loop. */
    movq $-1,area
    check 2,334,area,31,0,0x53053053,-22
    check 3,334,0,32,2,0,-22
    check 69,334,area+1,32,0,0x53053053,-22
    check 70,334,0,32,0,0x53053053,-14
    cmpq $-1,area
    jne fail
    check 1,334,area,32,0,0x53053053,0
    cmpq $0,area
    jne fail
    check 71,334,area,32,0,0x53053053,-16
    check 72,334,area,32,1,1,-1
    movq $cs,area+8
seq_start:
    cmpq $0,area+8
    jne seq_start
    jmp fail
seq_after:
    .long 0x53053053
seq_abort:
    cmpq $0,area+8
    jne fail
    check 73,334,area,32,1,0x53053053,0
    cmpl $-1,area+4
    jne fail
    check 74,334,area,32,1,0x53053053,-22
    check 75,309,area,area+4,0,0,0
    cmpq $0,area
    jne fail
    check 76,309,area,tail+5,0,0,-14
    check 77,15,0,0,0,0,-22
    check 78,13,10,bad_pc,0,8,-14
    check 79,13,10,bad_ret,0,8,-14
    check 80,13,10,action,0,8,0
    mov $123,%r12d
    movq %r12,%xmm0
    check 81,62,1,10,0,0,0
    cmp $123,%r12d
    jne fail
    movq %xmm0,%rax
    cmp $123,%rax
    jne fail
    cmpl $1,area+48
    jne fail
    check 82,13,10,normal,area,8,0
    cmpq $handler,area
    jne fail
    check 83,14,0,0,area,8,0
    cmpq $0,area
    jne fail
    movq $-1,area
    check 4,16,1,0x802c542a,area,0,-25
    check 5,16,2,0x5413,area,0,-25
    cmpq $-1,area
    jne fail
    /* FIONBIO must change F_GETFL. A failed copy must not change it. */
    check 48,41,2,2,0,0,3
    check 49,16,3,0x5421,ignore,0,0
    check 50,72,3,3,0,0,2050
    check 51,16,3,0x5421,tail+5,0,-14
    check 52,72,3,3,0,0,2050
    check 53,16,3,0x5421,normal,0,0
    check 54,72,3,3,0,0,2
    check 55,16,3,0x541b,normal,0,-14
    check 56,16,3,0x541b,area,0,0
    cmpl $0,area
    jne fail
    cmpl $-1,area+4
    jne fail
    check 57,16,3,0x5413,area,0,-25
    check 58,3,3,0,0,0,0
    check 59,16,3,0x541b,area,0,-9
    check 6,3,2,0,0,0,0
    check 7,16,2,0x5413,area,0,-9
    check 8,16,32,0x5401,area,0,-9
    check 9,186,0,0,0,0,1
    /* Mask size, operation, and both directions of the user copy. */
    check 10,14,2,mask,tail,8,0
    cmpq $0,tail
    jne fail
    check 11,14,3,term,0,8,-22
    check 12,14,2,term,0,9,-22
    check 13,14,2,tail+1,0,8,-14
    check 14,14,1,term,normal,8,-14
    check 15,14,0,0,tail,8,0
    cmpq $0x4000,tail
    jne fail
    check 16,14,1,term,tail,8,0
    cmpq $0x4000,tail
    jne fail
    /* Action size, signal range, immutable dispositions and rollback. */
    check 17,13,0,ignore,0,8,-22
    check 18,13,65,ignore,0,8,-22
    check 19,13,9,ignore,0,8,-22
    check 20,13,19,ignore,0,8,-22
    check 21,13,15,ignore,0,7,-22
    check 22,13,15,tail,0,8,-14
    check 23,13,15,custom,0,8,-95
    check 24,13,15,ignore,area,8,0
    cmpq $0,area
    jne fail
    movq $-1,tail
    check 25,13,15,normal,tail,8,-14
    cmpq $-1,tail
    jne fail
    check 26,13,15,0,area,8,0
    cmpq $1,area
    jne fail
    check 27,62,1,15,0,0,0
    check 28,234,1,1,15,0,0
    check 29,62,1,0,0,0,0
    check 30,62,999,0,0,0,-3
    check 31,62,1,65,0,0,-22
    check 32,234,1,999,0,0,-3
    check 33,234,1,1,65,0,-22
    check 60,200,1,15,0,0,0
    check 61,200,0,0,0,0,-22
    check 62,200,999,0,0,0,-3
    check 63,234,0,1,0,0,-22
    check 64,62,1,19,0,0,-95
    /* Distinct launch UID/GID. Failed calls must leave all three slots alone. */
    movq $-1,area
    movq $-1,area+8
    check 65,118,area,area+4,normal,0,-14
    check 66,120,area,tail+5,area+8,0,-14
    cmpq $-1,area
    jne fail
    cmpq $-1,area+8
    jne fail
    check 67,118,area,area+4,area+8,0,0
    .irp offset,0,4,8
        cmpl $1234,area+\offset
        jne fail
    .endr
    check 68,120,area,area+4,area+8,0,0
    .irp offset,0,4,8
        cmpl $5678,area+\offset
        jne fail
    .endr
    cmpl $-1,area+12
    jne fail
    check 34,127,normal,8,0,0,-14
    check 35,127,tail,9,0,0,-22
    check 36,127,tail,8,0,0,0
    cmpq $0,tail
    jne fail
    check 37,13,15,normal,area,8,0
    cmpq $1,area
    jne fail
    check 38,14,0,term,tail,8,0
    cmpq $0,tail
    jne fail
    mov $39,%ebx
    mov $57,%eax
    syscall
    test %rax,%rax
    jz child
    cmp $2,%rax
    jne fail
    check 40,61,2,area,0,0,2
    cmpl $15,area
    jne fail
    check 41,127,tail,8,0,0,0
    cmpq $0,tail
    jne fail
    check 42,14,1,term,tail,8,0
    cmpq $0x4000,tail
    jne fail
    xor %ebx,%ebx
fail:
    mov %ebx,%edi
    mov $60,%eax
    syscall
    ud2
child:
    check 43,186,0,0,0,0,2
    check 44,234,2,2,15,0,0
    check 45,127,tail,8,0,0,0
    cmpq $0x4000,tail
    jne fail
    check 46,1,1,marker,1,0,1
    check 47,14,1,term,0,8,0
    jmp fail
handler:
    cmp $10,%edi
    jne fail
    cmpl $10,(%rsi)
    jne fail
    cmpq $0,296(%rdx)
    jne fail
    lea 8(%rsp),%rax
    test $15,%al
    jne fail
    check 84,14,0,0,area,8,0
    cmpq $512,area
    jne fail
    incl area+48
    pxor %xmm0,%xmm0
    xor %r12d,%r12d
    ret
restorer:
    mov $15,%eax
    syscall
    ud2
