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
    js failed
    mov %rax,%rdi
    movb $1,(%rdi)
    mov $10,%eax
    xor %edx,%edx
    syscall
    test %rax,%rax
    jne failed
    movb (%rdi),%al
failed:
    mov $60,%eax
    mov $1,%edi
    syscall
    ud2
.section .note.GNU-stack,"",@progbits
