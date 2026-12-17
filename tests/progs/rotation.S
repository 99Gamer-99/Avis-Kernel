/* Three independent CPU-bound children, each with a private TID page. */
.section .rodata
marks: .ascii "ABC"
summary: .ascii " done\n"
.bss
.align 8
status: .skip 8
.text
.globl _start
_start:
    mov $9,%eax
    xor %edi,%edi
    mov $4096,%esi
    mov $3,%edx
    mov $34,%r10d
    mov $-1,%r8
    xor %r9d,%r9d
    syscall
    test %rax,%rax
    js bad
    mov %rax,%r15
    movl $-1,(%r15)
    xor %r12d,%r12d
spawn:
    mov $56,%eax
    mov $0x1200011,%edi
    xor %esi,%esi
    xor %edx,%edx
    mov %r15,%r10
    xor %r8d,%r8d
    syscall
    test %rax,%rax
    js bad
    jz child
    inc %r12d
    cmp $3,%r12d
    jne spawn
    cmpl $-1,(%r15)
    jne bad
collect:
    mov $61,%eax
    mov $-1,%rdi
    mov $status,%esi
    xor %edx,%edx
    xor %r10d,%r10d
    syscall
    test %rax,%rax
    jle bad
    cmpl $0,status
    jne bad
    dec %r12d
    jnz collect
    mov $1,%eax
    mov $1,%edi
    mov $summary,%esi
    mov $6,%edx
    syscall
    jmp done
child:
    mov $39,%eax
    syscall
    cmp (%r15),%eax
    jne bad
    mov $10,%r13d
round:
    mov $1,%eax
    mov $1,%edi
    lea marks(%r12),%rsi
    mov $1,%edx
    syscall
    cmp $1,%eax
    jne bad
    mov $200000,%ecx
cycle:
    dec %ecx
    jnz cycle
    dec %r13d
    jnz round
done:
    xor %edi,%edi
    jmp quit
bad:
    mov $3,%edi
quit:
    mov $60,%eax
    syscall
    ud2
.section .note.GNU-stack,"",@progbits
