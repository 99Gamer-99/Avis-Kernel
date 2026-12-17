/* hello-static v1. Linux x86-64 process entry, no runtime or libraries.
 * No argument: status 0. Argument "42": status 42. Exactly seven bytes. */
.section .rodata
msg: .ascii "Merhaba"
.text
.globl _start
_start:
    mov $1, %eax
    mov $1, %edi
    lea msg(%rip), %rsi
    mov $7, %edx
    syscall
    mov $99, %edi
    cmp $7, %rax
    jne 1f
#ifdef EXIT170
    mov $170, %edi              /* Separate fixture exercises bit 7 of exit. */
#else
    xor %edi, %edi
    cmpq $2, (%rsp)
    jne 1f
    mov 16(%rsp), %rax
    cmpw $0x3234, (%rax)
    jne 1f
    mov $42, %edi
#endif
1:  mov $60, %eax
    syscall
    ud2
.section .note.GNU-stack,"",@progbits
