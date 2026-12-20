/* Closing stdout and reducing rights in a child must not affect its parent.
 * Network revocation covers already open sockets, including read/write. */
.bss
buf: .skip 16
.text
.globl _start
.macro probe step,n,a,b,c,r
    mov $\step,%ebx
    mov $\n,%eax
    mov $\a,%rdi
    mov $\b,%rsi
    mov $\c,%rdx
    xor %r10d,%r10d
    syscall
    cmp $\r,%rax
    jne finish
.endm
_start:
    probe 1,0x4158,0,0,0,31
    probe 2,41,2,2,0,3
    probe 3,0x4158,1,15,0,0
    probe 4,41,2,2,0,-1
    probe 5,0,3,buf,1,-1
    probe 6,1,3,buf,1,-1
    probe 7,44,3,buf,1,-1
    probe 8,45,3,buf,1,-1
    mov $57,%eax
    syscall
    test %rax,%rax
    jz child
    mov $9,%ebx
    cmp $2,%rax
    jne finish
    probe 10,61,2,buf,0,2
    cmpl $10752,buf
    jne finish
    probe 11,0x4158,0,0,0,15
    probe 12,1,1,buf,0,0
    probe 13,3,3,0,0,0
    xor %ebx,%ebx
    jmp finish
child:
    probe 14,0x4158,0,0,0,15
    probe 15,0x4158,1,31,0,-1
    probe 16,0x4158,1,0,0,0
    probe 17,57,0,0,0,-1
    probe 18,59,0,0,0,-1
    probe 19,1,3,buf,1,-1
    probe 20,3,3,0,0,0
    probe 21,3,1,0,0,0
    probe 22,1,1,buf,0,-9
    mov $42,%ebx
finish:
    mov %ebx,%edi
    mov $60,%eax
    syscall
    ud2
.section .note.GNU-stack,"",@progbits
