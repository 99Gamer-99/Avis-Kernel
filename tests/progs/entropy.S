/* Standalone guest. Never send the actual samples to the console. */
.section .rodata
target: .asciz "tiny"
.balign 8
args: .quad target,0
.bss
.balign 4096
area: .skip 8192
.text
.globl _start
_start:
    mov $1,%ebx
    movq $-1,area
    movq $-1,area+8
    cmpq $1,(%rsp)
    je normal
    mov 16(%rsp),%rax
    cmpb $'x',(%rax)
    je replace

    /* The first request loses one word. No partial data may escape. */
    mov $318,%eax
    mov $area,%edi
    mov $16,%esi
    mov $1,%edx
    syscall
    cmp $-11,%rax
    jne fail
    jmp unchanged
replace:
    /* An unavailable AT_RANDOM must leave the caller runnable. */
    mov $59,%eax
    mov $target,%edi
    mov $args,%esi
    xor %edx,%edx
    syscall
    cmp $-11,%rax
    jne fail
unchanged:
    mov $2,%ebx
    cmpq $-1,area
    jne fail
    cmpq $-1,area+8
    jne fail
normal:
    /* Find AT_RANDOM after argv and the empty environment. */
    mov (%rsp),%rax
    lea 24(%rsp,%rax,8),%r12
    mov $3,%ebx
1:  cmpq $0,(%r12)
    je fail
    cmpq $25,(%r12)
    je 2f
    add $16,%r12
    jmp 1b
2:  mov 8(%r12),%r12
    mov (%r12),%rax
    test %rax,%rax
    jz fail
    cmpq $0,8(%r12)
    je fail
    cmp 8(%r12),%rax
    je fail
    mov $4,%ebx
    xor %r13d,%r13d
next:
    /* Both flags, crossing from one writable page into the next. */
    mov $318,%eax
    mov $area+4088,%edi
    mov $16,%esi
    mov %r13d,%edx
    syscall
    cmp $16,%rax
    jne fail
    mov area+4088,%rax
    mov area+4096,%rdx
    test %rax,%rax
    jz fail
    test %rdx,%rdx
    jz fail
    cmp %rax,%rdx
    je fail
    cmp (%r12),%rax
    je fail
    cmp 8(%r12),%rdx
    je fail
    mov %rax,area
    mov %rdx,area+8
    mov $area,%r12d
    inc %r13d
    cmp $2,%r13d
    jb next

    /* The second page of this request is absent. Preserve the first. */
    mov $5,%ebx
    movq $-1,area+8184
    mov $318,%eax
    mov $area+8184,%edi
    mov $16,%esi
    xor %edx,%edx
    syscall
    cmp $-14,%rax
    jne fail
    cmpq $-1,area+8184
    jne fail
    xor %ebx,%ebx
fail:
    mov %ebx,%edi
    mov $60,%eax
    syscall
    ud2
.section .note.GNU-stack,"",@progbits
