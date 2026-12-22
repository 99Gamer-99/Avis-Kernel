/* Compare Linux and Avis without assuming a particular PID or initial mask.
 * Neither process sends a signal. */
.section .rodata
.balign 8
bits: .quad 0x44100
zero: .quad 0
.bss
.balign 8
prev: .skip 8
status: .skip 8
.text
.globl _start
.macro mask step,how,set,old,size,result
    mov $\step,%ebx
    mov $14,%eax
    mov $\how,%edi
    mov $\set,%esi
    mov $\old,%edx
    mov $\size,%r10d
    syscall
    cmp $\result,%rax
    jne finish
.endm
_start:
    mask 1,2,bits,0,8,0
    mask 2,0,0,prev,8,0
    cmpq $0x4000,prev
    jne finish
    mask 3,3,zero,0,8,-22
    mask 4,2,zero,0,9,-22
    mask 5,2,1,0,8,-14
    mov $6,%ebx
    mov $57,%eax
    syscall
    test %rax,%rax
    js finish
    jz child
    mov %rax,%rdi
    mov $61,%eax
    mov $status,%esi
    xor %edx,%edx
    xor %r10d,%r10d
    syscall
    cmp %rdi,%rax
    jne finish
    mov $7,%ebx
    cmpl $0,status
    jne finish
    movq $-1,prev
    mask 8,0,0,prev,8,0
    cmpq $0x4000,prev
    jne finish
    xor %ebx,%ebx
finish:
    mov %ebx,%edi
    mov $60,%eax
    syscall
    ud2
child:
    mask 9,1,bits,prev,8,0
    cmpq $0x4000,prev
    jne finish
    mask 10,0,0,prev,8,0
    cmpq $0,prev
    jne finish
    xor %ebx,%ebx
    jmp finish
