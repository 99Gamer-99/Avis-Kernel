.section .rodata
lines:
.rept 32
.ascii "0123456789\n"
.endr
.ascii "Merhaba\n"
.set size,.-lines
.text
.globl _start
_start:
    mov $1,%eax
    mov $1,%edi
    mov $lines,%esi
    mov $size,%edx
    syscall
    cmp $size,%rax
    setne %dil
    mov $60,%eax
    syscall
.section .note.GNU-stack,"",@progbits
