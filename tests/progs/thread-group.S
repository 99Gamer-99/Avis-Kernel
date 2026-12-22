/* Same static binary on Linux and Avis. Exit 22 means the complete
 * request failed with EINVAL. No host C runtime or shared libraries. */
.section .rodata
marker: .ascii "N"
.bss
.balign 4096
stack: .skip 16384
top:
.balign 64
tls: .skip 64
ptid: .skip 4
ctid: .skip 4
result: .skip 4
pid: .skip 4
.text
.globl _start
.macro call flags
    mov $56,%eax
    mov $\flags,%edi
    mov $top,%esi
    mov $ptid,%edx
    mov $ctid,%r10d
    mov $tls,%r8d
    syscall
.endm
_start:
    mov $39,%eax
    syscall
    mov %eax,pid
    movl $-1,ctid
    movq $12345,tls
    /* CLONE_THREAD without SIGHAND must fail without updating either TID. */
    call 0x10100
    mov $71,%edi
    cmp $-22,%rax
    jne finish
    cmpl $-1,ctid
    jne finish
    cmpl $0,ptid
    jne finish
    mov $1,%eax
    mov $1,%edi
    mov $marker,%esi
    mov $1,%edx
    syscall
    /* VM | FS | FILES | SIGHAND | THREAD | SETTLS | PARENT_SETTID |
     * CHILD_SETTID | CHILD_CLEARTID. Stack top is 16-byte aligned. */
    call 0x1390f00
    test %rax,%rax
    jz child
    jg parent
    neg %eax
    mov %eax,%edi
    jmp finish
parent:
    mov $72,%edi
    cmp %eax,ptid
    jne finish
    cmp %eax,pid
    je finish
    mov $10000,%r12d
wait:
    cmpl $0,ctid
    je cleared
    mov $24,%eax
    syscall
    dec %r12d
    jnz wait
    mov $73,%edi
    jmp finish
cleared:
    mov $74,%edi
    cmpl $1,result
    jne finish
    xor %edi,%edi
finish:
    mov $60,%eax
    syscall
    ud2
child:
    mov $75,%edi
    cmp $top,%rsp
    jne finish
    cmpq $12345,%fs:0
    jne finish
    mov $186,%eax
    syscall
    cmp %eax,ctid
    jne finish
    cmp %eax,ptid
    jne finish
    mov $39,%eax
    syscall
    cmp %eax,pid
    jne finish
    movl $1,result
    xor %edi,%edi
    jmp finish
