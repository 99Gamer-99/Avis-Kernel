/* Avis scalar ABI check. Return the failing step in the exit status. */
.bss
.balign 4096
area: .skip 8192
.text
.globl _start
_start:
    mov $1, %ebx
    test $15, %rsp
    jnz fail
    cmpq $1, (%rsp)
    jne fail
    mov 8(%rsp), %rax
    cmpb $'c', (%rax)
    jne fail
    mov 16(%rsp), %rax
    or 24(%rsp), %rax
    jnz fail
    mov $2, %ebx
    cmpq $6, 32(%rsp)
    jne fail
    cmpq $4096, 40(%rsp)
    jne fail
    cmpq $9, 48(%rsp)
    jne fail
    cmpq $_start, 56(%rsp)
    jne fail
    cmpq $3, 64(%rsp)
    jne fail
    mov 72(%rsp), %rdx
    cmpl $1, (%rdx)
    jne fail
    cmpq $5, 80(%rsp)
    jne fail
    cmpq $0, 88(%rsp)
    je fail
    cmpq $4, 96(%rsp)
    jne fail
    cmpq $56, 104(%rsp)
    jne fail
    cmpq $25, 112(%rsp)
    jne fail
    mov 256(%rsp), %rax
    or 264(%rsp), %rax
    jnz fail
    mov $3, %ebx
    xor %eax, %eax
    mov $area, %edi
    mov $1024, %ecx
    repe scasq
    jne fail
    movl $0x0a5a0041, area+4094
    mov $4, %ebx
    mov $1, %eax
    mov $2, %edi
    mov $area+4094, %esi
    mov $4, %edx
    mov %rsp, %rbp
    mov $8, %r8
    mov $9, %r9
    mov $10, %r10
    mov $12, %r12
    mov $13, %r13
    mov $14, %r14
    mov $15, %r15
    std
    stc
    syscall
back:
    mov %rax, area+32
    jnc fail
    pushfq
    pop %rax
    cld
    and $0x601, %eax
    cmp $0x601, %eax
    jne fail
    cmpq $4, area+32
    jne fail
    movq $0, area+32
    cmp $back, %rcx
    jne fail
    and $0x601, %r11d
    cmp $0x601, %r11d
    jne fail
    cmp %rbp, %rsp
    jne fail
    cmp $4, %rbx
    jne fail
    cmp $2, %rdi
    jne fail
    cmp $area+4094, %rsi
    jne fail
    cmp $4, %rdx
    jne fail
    .irp n,8,9,10,12,13,14,15
        cmp $\n, %r\n
        jne fail
    .endr

.macro probe step, number, fd, address, size, expected
    mov $\step, %ebx
    mov $\number, %rax
    mov $\fd, %rdi
    mov $\address, %rsi
    mov $\size, %rdx
    syscall
    cmp $\expected, %rax
    jne fail
.endm
    probe 5, 1, 1, 0x100000, 1, -14
    probe 6, 1, 1, 0x20000000, 1, -14
    probe 7, 1, 1, area+8191, 2, -14
    probe 8, 1, 1, -2, 4, -14
    probe 9, 1, 1, area, 0x7fffffffffffffff, -14
    probe 10, 1, 1, area, -1, -22
    probe 11, 1, 1, area, 0x8000000000000000, -22
    probe 12, 1, 0, area, 1, -9
    probe 13, 1, 3, area, 1, -9
    probe 14, 1, 0x100000001, area, 1, -9
    probe 15, 1, 1, -1, 0, 0
    probe 16, 0x100000001, 1, area, 1, -38
    probe 17, 1, 1, area+4094, 4, 4
    probe 18, 1, 1, area+8191, 1, 1
    probe 19, 1, 2, area, 257, 257
    xor %ebx, %ebx
fail:
    mov %ebx, %edi
    mov $60, %eax
    syscall
    ud2
.section .note.GNU-stack,"",@progbits
