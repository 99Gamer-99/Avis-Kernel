/* Ring 3 entry. No calls or stack arguments. Inspect the 512-byte image
 * before and after write and a measured PIT interval. Exit with failing step. */
/* Keep wait_start/end for the IRQ trace without recording GCC's temp name. */
.file "fp.S"
.bss
.balign 16
before: .skip 512
after: .skip 512
.section .rodata
cw: .short 0x077f
mxcsr: .long 0x3f80
msg: .byte 0x46
.text
/* ELF entry. No register arguments or preserved registers. RSP%16=0.
 * Changes only process state and the tested ABI, then exits or faults. */
.globl _start, wait_start, wait_end
_start:
    mov $1, %ebx
    fxsave64 before
    cmpw $0x037f, before
    jne fail
    cmpl $0x1f80, before+24
    jne fail
    cmpb $0, before+4
    jne fail
    mov $before+32, %edi
    mov $48, %ecx
    xor %eax, %eax
    repe scasq
    jne fail
    fldcw cw
    ldmxcsr mxcsr
    fld1
    fldpi
    fldl2t
    fldl2e
    fldlg2
    fldln2
    fldz
    fld1
    .irp n,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15
        mov $(0x12345000+\n), %eax
        movd %eax, %xmm\n
        pshufd $0, %xmm\n, %xmm\n
    .endr
    mov $2, %ebx
    fxsave64 before
    cmpb $255, before+4
    jne fail
    cmpw $0x077f, before
    jne fail
    cmpl $0x3f80, before+24
    jne fail
    mov $1, %eax
    mov $1, %edi
    mov $msg, %esi
    mov $1, %edx
    syscall
    cmp $1, %rax
    jne fail
.macro compare_fp
    fxsave64 after
    mov $before, %esi
    mov $after, %edi
    mov $52, %ecx
    repe cmpsq
    jne fail
.endm
    mov $3, %ebx
    compare_fp
    mov $1000000, %ecx
wait_start:
    dec %ecx
    jnz wait_start
wait_end:
    mov $4, %ebx
    compare_fp
    xor %ebx, %ebx
fail:
    mov %ebx, %edi
    mov $60, %eax
    syscall
    ud2
.section .note.GNU-stack,"",@progbits
