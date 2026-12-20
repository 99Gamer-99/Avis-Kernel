/* After exec the child cannot regain input, write, fork or network access. */
.text
.globl _start
_start:
.macro test step,n,a,b,r
    mov $\step,%ebx
    mov $\n,%eax
    mov $\a,%edi
    mov $\b,%esi
    syscall
    cmp $\r,%rax
    jne done
.endm
    test 1,0x4158,0,0,8
    test 2,0x4158,1,15,-1
    test 3,0,0,0,-1
    test 4,57,0,0,-1
    test 5,41,2,1,-1
    test 6,263,0,0,-1
    test 7,0x415a,16,0,-1
    test 9,0x415b,0,1,-22
    /* Console output must not interpret control bytes. Writes still report
     * the original length on stdout and stderr. */
    mov $8,%ebx
    mov $1,%edi
1:  mov $1,%eax
    lea sample(%rip),%rsi
    mov $(tail-sample),%edx
    syscall
    cmp $(tail-sample),%rax
    jne done
    inc %edi
    cmp $3,%edi
    jb 1b
    mov $43,%ebx
done:
    mov %ebx,%edi
    mov $60,%eax
    syscall
    ud2
.section .rodata
sample:
    .ascii "text: "
    .byte 8,13,27,127,155,255
    .ascii " ~\n"
tail:
.section .note.GNU-stack,"",@progbits
