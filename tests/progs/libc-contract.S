/* Standalone Linux x86-64 ABI client. No C calls. A failed comparison
 * exits with its step number, success uses the low byte of exit_group. */
.section .rodata
path: .asciz "/proc/self/exe"
other: .asciz "/proc/self/exe2"
stat:
    .zero 16
    .quad 1, 0x2190
    .zero 24
    .quad 4096
    .zero 80
.bss
.balign 4096
area: .skip 8192
.text
/* ELF entry. No register arguments or preserved registers. RSP%16=0.
 * Changes only process state and the tested ABI, then exits or faults. */
.globl _start
_start:
.macro probe id, number, a, b, c, d, result
    mov $\id, %ebx
    mov $\number, %eax
    mov $\a, %rdi
    mov $\b, %rsi
    mov $\c, %rdx
    mov $\d, %r10
    syscall
    cmp $\result, %rax
    jne fail
.endm
    probe 1, 5, 0, area, 0, 0, -9
    probe 2, 5, 3, area, 0, 0, -9
    probe 3, 5, 1, 0x100000, 0, 0, -14
    probe 4, 5, 1, path, 0, 0, -14
    movq $-1, area+8184
    probe 5, 5, 1, area+8184, 0, 0, -14
    cmpq $-1, area+8184
    jne fail
    mov $area+4024, %edi
    mov $18, %ecx
    mov $-1, %rax
    rep stosq
    probe 6, 5, 2, area+4024, 0, 0, 0
    mov $area+4024, %edi
    mov $stat, %esi
    mov $18, %ecx
    repe cmpsq
    jne fail
    probe 7, 302, 0, 3, 0, area, 0
    cmpq $65536, area
    jne fail
    cmpq $65536, area+8
    jne fail
    probe 8, 302, 1, 7, 0, area, 0
    cmpq $3, area
    jne fail
    cmpq $3, area+8
    jne fail
    probe 9, 302, 2, 3, 0, area, -1
    probe 10, 302, 0, 1, 0, area, -22
    probe 11, 302, 0, 3, area, area, -1
    probe 12, 302, 0, 3, 0, path, -14
    probe 13, 158, 0x1234, area, 0, 0, -22
    probe 14, 158, 0x1002, 0x100000, 0, 0, -1
    probe 15, 158, 0x1002, 0x40000000, 0, 0, -1
    probe 16, 158, 0x1002, 0x30000000, 0, 0, -14
    probe 17, 158, 0x1003, area, 0, 0, 0
    cmpq $0, area
    jne fail
    probe 18, 158, 0x1002, area+8, 0, 0, 0
    probe 19, 158, 0x1003, area, 0, 0, 0
    cmpq $area+8, area
    jne fail
    cmpq $3, %fs:0
    jne fail
    probe 20, 158, 0x1003, area+8190, 0, 0, -14
    probe 21, 218, area, 0, 0, 0, 1
    probe 22, 218, area+8191, 0, 0, 0, -14
    probe 23, 218, 0x100000, 0, 0, 0, -14
    probe 24, 273, area, 24, 0, 0, 0
    probe 25, 273, area, 23, 0, 0, -22
    probe 26, 273, area+8170, 24, 0, 0, -14
    movb $123,area+10
    probe 27, 267, -100, path, area, 10, 10
    movabs $0x6f632d6362696c2f,%rax
    cmp %rax,area
    jne fail
    cmpw $0x746e,area+8
    jne fail
    cmpb $123,area+10
    jne fail
    probe 28, 267, -100, path, path, 10, -14
    probe 29, 267, -100, 0x100000, area, 10, -14
    probe 30, 267, -100, path, area, 0, -22
    probe 31, 267, 1, path, area, 10, -9
    probe 32, 267, -100, other, area, 10, -2
    probe 33, 267, -100, path, area+8191, 2, -14
    probe 34, 318, area, 17, 0, 0, -22
    probe 35, 318, area, 1, 2, 0, -22
    probe 36, 318, path, 1, 0, 0, -14
    probe 37, 318, area, 0, 0, 0, 0
    probe 38, 318, area+128, 16, 1, 0, 16
    mov area+128, %rax
    test %rax, %rax
    jz fail
    cmp area+136, %rax
    je fail
    cmpq $0, area+136
    je fail
    # Last writable byte, before any brk growth. No eighth byte is available.
    probe 67, 318, area+8191, 1, 0, 0, 1
    probe 39, 334, area, 31, 0, 0x53053053, -22
    probe 40, 334, area, 32, 0, 0x53053053, 0
    probe 67, 334, area, 32, 1, 0x53053053, 0
    probe 41, 10, area+1, 4096, 1, 0, -22
    probe 42, 10, area, 4096, 7, 0, -1
    probe 43, 10, 0x100000, 4096, 1, 0, -1
    probe 44, 10, area, 4096, 5, 0, -1
    probe 45, 10, area, 4096, 0, 0, -1
    probe 46, 10, area, 4096, 9, 0, -22
    probe 47, 10, area, 0, 1, 0, -22
    probe 48, 10, area, -1, 1, 0, -1
    probe 49, 10, area, 8193, 1, 0, -14
    movq $1, area
    probe 50, 10, area, 1, 1, 0, 0
    probe 51, 10, area, 4096, 3, 0, -1
    probe 52, 5, 1, area, 0, 0, -14
    probe 53, 10, 0x40000000, 4096, 1, 0, -1
    probe 54, 267, -100, path, area+4096, -1, -22
    probe 55, 267, -100, other, 0, 10, -2
    # Also catch over-copy when the neighboring bytes are writable.
    movq $-1, area+4097
    probe 56, 318, area+4096, 1, 0, 0, 1
    cmpq $-1, area+4097
    jne fail
    probe 57, 1, 1, 0x3ffef000, 0, 0, 0
    probe 58, 12, 0, 0, 0, 0, area+8192
    probe 59, 12, area+8193, 0, 0, 0, area+8193
    movb $1, area+8192
    probe 60, 12, area+8191, 0, 0, 0, area+8193
    probe 61, 12, area+8192+262145, 0, 0, 0, area+8193
    probe 62, 12, area+8192+262144, 0, 0, 0, area+8192+262144
    cmpb $1, area+8192
    jne fail
    movb $1, area+8192+262143
    probe 63, 12, area+8192, 0, 0, 0, area+8192
    probe 64, 12, area+8192+262144, 0, 0, 0, area+8192+262144
    mov $area+8192, %edi
    mov $32768, %ecx
    xor %eax, %eax
    repe scasq
    jne fail
    probe 65, 12, area+8192, 0, 0, 0, area+8192
    # Invalid W+X is rejected before any inspection of a missing leaf.
    probe 66, 10, 0x30000000, 4096, 7, 0, -1
    mov $426, %edi
    mov $231, %eax
    syscall
    ud2
fail:
    mov %ebx, %edi
    mov $60, %eax
    syscall
    ud2
.section .note.GNU-stack,"",@progbits
