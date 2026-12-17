/* A failed protection must reach the unexpected exit, never count as a fault. */
.text
/* ELF entry. No register arguments or preserved registers. RSP%16=0.
 * Changes only process state and the tested ABI, then exits or faults. */
.globl _start
_start:
#if defined(READ)
    movb 0x100000, %al
#elif defined(WRITE)
    movb $0, 0x8000
#elif defined(SPIN)
1:  jmp 1b
#elif defined(MP_NX)
    mov $10, %eax
    mov $second, %edi
    mov $1, %esi
    mov $1, %edx
    syscall
    test %rax, %rax
    jne failed
    jmp second
    .balign 4096
second:
failed:
#elif defined(STACK_LOW)
    mov $0x3ffef000, %rsp
    push %rax
#elif defined(STACK_HIGH)
    movb $1, 0x3ffff000
#elif defined(BRK_HIGH) || defined(BRK_SHRINK) || defined(HEAP_NX) || defined(MP_RO)
    mov $12, %eax
    xor %edi, %edi
    syscall
    mov %rax, %rbx
    lea 4096(%rbx), %rdi
    mov $12, %eax
    syscall
    cmp %rdi, %rax
    jne failed
    movb $0xc3, (%rbx)
#if defined(BRK_HIGH)
    movb $1, 4096(%rbx)
#elif defined(BRK_SHRINK)
    mov %rbx, %rdi
    mov $12, %eax
    syscall
    cmp %rdi, %rax
    jne failed
    movb $1, (%rbx)
#elif defined(HEAP_NX)
    call *%rbx
#else
    mov %rbx, %rdi
    mov $4096, %esi
    mov $1, %edx
    mov $10, %eax
    syscall
    test %rax, %rax
    jne failed
    cmpb $0xc3, (%rbx)
    jne failed
    movb $1, (%rbx)
#endif
failed:
#else
#error Select a fault
#endif
    mov $60, %eax
    mov $77, %edi
    syscall
    ud2
.section .note.GNU-stack,"",@progbits
