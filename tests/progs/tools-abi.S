/* Standalone x86-64 caller for AVFS + synthetic account. Every nonzero
 * exit code identifies one comparison. Run in an Avis guest only. */
.section .rodata
link: .asciz "/lib"
relative: .asciz "lib"
root: .asciz "/"
slash: .asciz "/lib/"
file: .asciz "/etc/group"
missing: .asciz "/etc/missing"
.balign 8
short: .quad 0, 10000001
zero: .quad 0, 0
bad_ns: .quad 0, 1000000000
bad_sec: .quad -1, 0
limit: .quad 1, 0
large: .quad 2, 0
.section .bss
.balign 8
out: .skip 160
.section .text
.globl _start
.macro check no, call, a, b, c, d, expected
    mov $\no,%ebx
    mov $\call,%eax
    mov $\a,%rdi
    mov $\b,%rsi
    mov $\c,%rdx
    mov $\d,%r10
    syscall
    cmp $\expected,%rax
    jne done
.endm
_start:
    movq $-1,out
    movq $-1,out+8
    check 1,204,0,128,out,0,8
    cmpq $1,out
    jne done
    cmpq $-1,out+8
    jne done
    check 2,204,1,8,out,0,8
    check 3,204,0,4,out,0,-22
    check 4,204,0,9,out,0,-22
    check 5,204,0,8,link,0,-14
    check 6,204,3,8,out,0,-95
    movq $-1,out
    check 7,89,link,out,3,0,3
    cmpl $0xff727375,out
    jne done
    check 8,267,-100,link,out,32,7
    movabs $0xff62696c2f727375,%rdx
    cmp %rdx,out
    jne done
    check 9,89,missing,out,32,0,-2
    check 10,89,file,out,32,0,-22
    check 11,89,slash,out,32,0,-22
    check 12,89,link,out,0,0,-22
    check 13,89,link,link,1,0,-14
    check 14,267,999,relative,out,32,-9
    check 15,262,-100,link,out,0x900,0
    cmpw $0xa1ff,out+24
    jne done
    cmpq $7,out+48
    jne done
    check 16,262,-100,link,out,0,0
    cmpw $0x416d,out+24
    jne done
    check 17,262,-100,file,out,0x100,0
    cmpq $15,out+48
    jne done
    check 18,262,-100,file,out,0x4000,-22
    check 19,262,-100,file,link,0,-14
    check 20,262,-100,missing,out,0,-2
    check 21,257,-100,root,65536,0,3
    check 22,267,3,relative,out,32,7
    check 23,0x4157,3,0,0,0,0
    check 24,267,3,relative,out,32,-13
    check 25,262,3,relative,out,256,-13
    check 26,3,3,0,0,0,0
    check 27,257,-100,root,0xb0900,0,3
    check 28,72,3,1,0,0,1
    check 29,72,3,3,0,0,0x38800
    check 30,72,3,4,0,0,-38
    check 31,3,3,0,0,0,0
    check 32,72,3,3,0,0,-9
    check 33,257,-100,file,0,0,3
    check 34,72,3,1,0,0,0
    check 35,72,3,3,0,0,0x8000
    check 40,72,3,2,1,0,0
    check 41,72,3,1,0,0,1
    check 42,72,3,2,2,0,-22
    check 43,72,3,1,0,0,1
    check 44,72,3,2,0,0,0
    check 45,72,3,1,0,0,0
    check 46,72,1,2,1,0,-95
    /* Duplication shares file position, not close-on-exec or rights changes. */
    check 47,72,3,1030,31,0,31
    check 48,72,31,1,0,0,1
    check 49,72,3,1,0,0,0
    check 50,72,3,0,31,0,-24
    check 51,72,3,0,32,0,-22
    check 52,72,31,0,3,0,4
    check 53,72,4,1,0,0,0
    check 54,0,4,out,2,0,2
    cmpw $0x7661,out
    jne done
    check 55,8,31,0,1,0,2
    check 56,0,3,out,1,0,1
    cmpb $105,out
    jne done
    check 57,8,4,0,1,0,3
    check 58,0x4157,4,0,0,0,0
    check 59,72,4,1030,0,0,5
    check 60,0,5,out,1,0,-13
    check 61,5,5,out,0,0,-13
    check 62,3,4,0,0,0,0
    check 63,3,5,0,0,0,0
    check 64,257,-100,file,0,0,4
    check 65,0,4,out,2,0,2
    check 66,8,31,0,1,0,3
    check 67,3,4,0,0,0,0

    /* Invalid, zero and nonzero waits. An actual elapsed-time check rejects
     * a stub that accepts the request and returns without sleeping. */
    check 68,230,2,0,short,0,-22
    check 69,230,1,2,short,0,-22
    check 90,230,1,1,zero,0,0
    check 70,230,1,0,0,0,-14
    check 71,230,0,0,bad_sec,0,-22
    check 72,35,bad_ns,0,0,0,-22
    check 73,35,large,0,0,0,-11
    check 74,35,zero,0,0,0,0
    check 75,228,1,out,0,0,0
    check 76,230,0,0,short,0,0
    check 77,228,1,out+16,0,0,0
    mov out+16,%rax
    sub out,%rax
    imul $1000000000,%rax
    add out+24,%rax
    sub out+8,%rax
    cmp $20000000,%rax
    jl done
    check 78,35,limit,0,0,0,-11

    /* A child consumes through fd 31 while PID 1 waits for its status.
     * Reopening fd 3 in the child must leave the parent's alias untouched. */
    mov $79,%ebx
    mov $57,%eax
    syscall
    test %rax,%rax
    jz child
    cmp $2,%rax
    jne done
    movl $-1,out
    check 80,61,2,out,0,0,2
    mov out,%eax
    test %eax,%eax
    jz reaped
    shr $8,%eax
    test %eax,%eax
    cmovne %eax,%ebx
    jmp done
child:
    check 81,3,3,0,0,0,0
    check 82,257,-100,file,0,0,3
    check 83,35,short,0,0,0,0
    check 84,0,31,out,1,0,1
    cmpb $115,out
    jne done
    check 85,8,3,0,1,0,0
    xor %ebx,%ebx
    jmp done
reaped:
    check 86,8,3,0,1,0,4
    check 87,8,31,0,1,0,4
    check 88,3,31,0,0,0,0
    check 89,72,31,1030,0,0,-9
    check 36,3,3,0,0,0,0
    check 37,72,1,3,0,0,1
    check 38,3,1,0,0,0,0
    check 39,72,1,3,0,0,-9
    xor %ebx,%ebx
done:
    mov %ebx,%edi
    mov $60,%eax
    syscall
    ud2
.section .note.GNU-stack,"",@progbits
