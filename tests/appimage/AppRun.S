/* Flat position independent .text, wrapped by the fixture builder in one RX LOAD.
 * Linux x86-64 process entry. Print APPDIR and every user argument. */
.text
.globl _start
_start:
    mov (%rsp),%r12
    mov 16(%rsp,%r12,8),%rsi
    test %rsi,%rsi
    jz invalid
    # After argv[], NULL, APPDIR, LANG, NULL, inspect the actual auxiliary vector.
    lea 40(%rsp,%r12,8),%rax
1:  cmpq $0,(%rax)
    je invalid
    cmpq $6,(%rax)
    je 2f
    add $16,%rax
    jmp 1b
2:  cmpq $4096,8(%rax)
    jne invalid
    mov %rsi,%r13
    lea hello(%rip),%rsi
    call line
    mov %r13,%rsi
    call line
    mov $1,%r13d
next:
    cmp %r12,%r13
    jae done
    mov 8(%rsp,%r13,8),%rsi
    call line
    inc %r13
    jmp next
done:
    xor %edi,%edi
    cmp $2,%r12
    jne exit
    mov 16(%rsp),%rsi
    cmpb $'!',(%rsi)
    jne normal
    cmpb $0,1(%rsi)
    jne normal
    ud2
normal:
    cmpb $'4',(%rsi)
    jne error_arg
    cmpw $'2',1(%rsi)
    jne exit
    mov $42,%edi
    jmp exit
error_arg:
    cmpb $'h',(%rsi)
    jne exit
    cmpb $'a',1(%rsi)
    jne exit
    cmpb $'t',2(%rsi)
    jne exit
    cmpw $'a',3(%rsi)
    jne exit
    mov $7,%edi
exit:
    mov $60,%eax
    syscall
    ud2
line:
    xor %edx,%edx
1:  cmpb $0,(%rsi,%rdx)
    je 2f
    inc %edx
    jmp 1b
2:  mov $1,%edi
    mov $1,%eax
    syscall
    cmp %rax,%rdx
    jne invalid
    mov $1,%edx
    lea lf(%rip),%rsi
    mov $1,%eax
    syscall
    ret
invalid:
    mov $99,%edi
    jmp exit
lf: .byte 10
hello: .asciz "Merhaba"
.section .note.GNU-stack,"",@progbits
