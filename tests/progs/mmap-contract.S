.section .rodata
name: .asciz "line"
.text
.globl _start
_start:
.macro check n,call,addr,len,prot,flags,fd,off,res
    mov $\n,%ebx
    mov $\call,%eax
    mov $\addr,%rdi
    mov $\len,%rsi
    mov $\prot,%rdx
    mov $\flags,%r10
    mov $\fd,%r8
    mov $\off,%r9
    syscall
    cmp $\res,%rax
    jne fail
.endm
    check 1,9,0,0,3,34,-1,0,-22
    check 2,9,0,4096,1,2,-1,0,-9
    check 3,9,0,4096,1,34,-1,1,-22
    check 4,9,0x20000001,4096,3,50,-1,0,-22
    check 5,9,0x20000000,12288,3,50,-1,0,0x20000000
    movb $1,0x20000000
    movb $2,0x20001000
    movb $3,0x20002000
    check 6,9,0x20001000,4096,3,0x100022,-1,0,-17
    check 7,11,0x20001000,4096,0,0,0,0,0
    check 8,9,0x20001000,4096,3,0x100022,-1,0,0x20001000
    cmpb $0,0x20001000
    jne fail
    cmpb $1,0x20000000
    jne fail
    cmpb $3,0x20002000
    jne fail
    check 9,10,0x20000000,4096,0,0,0,0,0
    check 10,1,1,0x20000000,1,0,0,0,-14
    check 11,10,0x20000000,4096,1,0,0,0,0
    cmpb $1,0x20000000
    jne fail
    check 12,257,-100,name,0,0,0,0,3
    check 13,9,0x20000000,4096,5,18,3,0,0x20000000
    cmpb $77,0x20000000
    jne fail
    check 14,11,0x20000000,12288,0,0,0,0,0
    cmpq $1,(%rsp)
    je ok
    check 15,9,0,4096,7,34,-1,0,-22
    check 16,9,0x100000,4096,1,50,-1,0,-1
    check 17,9,0,16777217,3,34,-1,0,-12
    check 18,9,0,4096,3,1,3,0,-22
    check 19,9,0,4096,7,2,3,0,-22
    check 20,9,0x20000000,4096,3,50,-1,0,0x20000000
    check 21,10,0x20000000,4096,7,0,0,0,-22
    check 22,11,0x20000000,4096,0,0,0,0,0
    check 23,11,0x20000000,4096,0,0,0,0,-22
    check 24,9,0x20000000,4096,3,50,-1,0,0x20000000
    movb $44,0x20000008
    check 25,9,0x20000000,4096,3,50,-1,0,0x20000000
    cmpb $0,0x20000008
    jne fail
    check 26,9,0x21000000,4096,3,50,-1,0,-1
    check 27,9,0,0x1000000,1,34,-1,0,-12
    check 28,9,0,4096,1,2,3,4096,-22
    check 29,9,0,4096,1,2,3,-4096,-22
    check 30,10,0x20000000,8192,1,0,0,0,-22
    movb $1,0x20000000
    check 31,11,0x20000000,8192,0,0,0,0,-22
    check 32,9,0x20000000,4096,1,0x100022,-1,0,-17
    check 33,9,0x100000,4096,1,18,3,0,-1
    check 34,9,0x20001000,1,3,50,-1,0,0x20001000
    check 35,0,3,0x20001fff,2,0,0,0,-14
    check 36,0,3,0x20000fff,2,0,0,0,2
    cmpw $0x654d,0x20000fff
    jne fail
    check 37,9,0,4096,3,34,-1,0,0x20002000
    check 38,11,0x20001000,4096,0,0,0,0,0
    check 39,9,0,4096,3,34,-1,0,0x20001000
ok:
    xor %ebx,%ebx
fail:
    mov %ebx,%edi
    mov $60,%eax
    syscall
    ud2
.section .note.GNU-stack,"",@progbits
