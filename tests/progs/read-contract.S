.section .rodata
file: .asciz "line"
root: .asciz "/../../line"
loopname: .asciz "loop"
missing: .asciz ""
notdir: .asciz "line/test"
longname: .fill 1025,1,97
.byte 0
.bss
.balign 4096
area: .skip 4096
.text
.globl _start
_start:
.macro check step,n,a,b,c,r
    mov $\step,%ebx
    mov $\n,%eax
    mov $\a,%rdi
    mov $\b,%rsi
    mov $\c,%rdx
    xor %r10d,%r10d
    syscall
    cmp $\r,%rax
    jne fail
.endm
    check 1,257,-100,file,0,3
    check 2,0,3,area,0,0
    check 3,0,3,area,3,3
    cmpw $0x654d,area
    jne fail
    check 4,8,3,0,1,3
    check 5,8,3,-2,2,6
    check 6,0,3,area,4,2
    cmpw $0x0a61,area
    jne fail
    check 7,0,3,area,4,0
    check 8,8,3,-1,0,-22
    check 9,8,3,0,0,0
    check 10,0,3,file,1,-14
    check 11,8,3,0,1,0
    check 12,5,3,area,0,0
    cmpq $8,area+48
    jne fail
    cmpw $0100644,area+24
    jne fail
    cmpq $8,area+64
    jne fail
    check 13,5,3,file,0,-14
    check 14,3,3,0,0,0
    check 15,0,3,area,1,-9
    check 16,3,3,0,0,-9
    check 17,257,-100,missing,0,-2
    check 18,257,-100,loopname,0,-40
    check 19,257,-100,notdir,0,-20
    check 20,257,-100,longname,0,-36
    check 21,257,-100,1,0,-14
    check 22,8,3,0,0,-9
    check 23,257,-100,file,0x10000,-20
    check 24,257,1,file,0,-20
    check 25,257,-100,file,0x80000,3
    check 26,8,3,0,9,-22
    check 27,3,3,0,0,0
    # Extra Avis profile, with an argument. Linux ignores some unknown flags.
    cmpq $1,(%rsp)
    je native
    check 28,257,-100,root,0,3
    check 29,257,-100,file,0x40000000,-22
    check 30,8,3,0x7fffffffffffffff,0,-22
    check 31,0,3,area+4095,2,-14
    check 32,3,3,0,0,0
native:
    .irp fd,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
        check 33,257,-100,file,0,\fd
    .endr
    check 34,257,-100,file,0,-24
    xor %ebx,%ebx
fail:
    mov %ebx,%edi
    mov $60,%eax
    syscall
    ud2
.section .note.GNU-stack,"",@progbits
