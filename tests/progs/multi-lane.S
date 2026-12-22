/* All 16 TID slots in use at once. An extra clone must not publish either
 * output TID. Wake one waiter, then the rest, and recycle the entire pool. */
.bss
.balign 4096
stacks: .skip 16*8192
.balign 64
ptids: .skip 64
ctids: .skip 64
tls: .skip 16*64
gate: .skip 4
done: .skip 4
.text
.globl _start
_start:
    mov $3,%r15d
round:
    movl $0,done
    xor %r12d,%r12d
spawn:
    mov %r12d,%esi
    shl $13,%esi
    add $stacks+8192,%esi
    lea ptids(,%r12,4),%rdx
    lea ctids(,%r12,4),%r10
    mov %r12d,%r8d
    shl $6,%r8d
    add $tls,%r8d
    mov %r12,(%r8)
    movl $-1,(%rdx)
    movl $-1,(%r10)
    mov $0x1390f00,%edi
    mov $56,%eax
    syscall
    test %rax,%rax
    jz worker
    cmp $15,%r12d
    je full
    mov $11,%edi
    test %rax,%rax
    js fail
    cmp %eax,(%rdx)
    jne fail
    cmp %eax,(%r10)
    jne fail
    inc %r12d
    jmp spawn
full:
    mov $12,%edi
    cmp $-11,%rax
    jne fail
    cmpl $-1,(%rdx)
    jne fail
    cmpl $-1,(%r10)
    jne fail
    mov $4096,%ebp
    xor %ebx,%ebx
wake:
    mov $24,%eax
    syscall
    mov $1,%edx
    test %ebx,%ebx
    jz single
    mov $14,%edx
single:
    mov $202,%eax
    mov $gate,%edi
    mov $129,%esi
    syscall
    mov $13,%edi
    cmp %rdx,%rax
    ja fail
    add %eax,%ebx
    cmp $15,%ebx
    je join
    dec %ebp
    jnz wake
    jmp fail
join:
    mov $24,%eax
    syscall
    mov $14,%edi
    dec %ebp
    jz fail
    mov $15,%ecx
    lea ctids(%rip),%rdi
    xor %eax,%eax
    repe scasl
    jne join
    mov $15,%edi
    cmpl $15,done
    jne fail
    dec %r15d
    jnz round
    xor %edi,%edi
fail:
    mov $231,%eax
    syscall
    ud2
worker:
    mov $16,%edi
    cmp %fs:0,%r12
    jne fail
    mov $186,%eax
    syscall
    cmp %eax,ctids(,%r12,4)
    jne fail
    mov $202,%eax
    mov $gate,%edi
    mov $128,%esi
    xor %edx,%edx
    xor %r10d,%r10d
    syscall
    mov $17,%edi
    test %rax,%rax
    jnz fail
    cmp %fs:0,%r12
    jne fail
    lock incl done
    mov $60,%eax
    xor %edi,%edi
    syscall
    ud2
.section .note.GNU-stack,"",@progbits
