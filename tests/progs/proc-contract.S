.section .rodata
cmd: .asciz "tiny"
arg: .asciz "42"
bad: .asciz "bad"
note: .asciz "note"
.p2align 3
args: .quad cmd,arg,0
.bss
status: .skip 8
.text
.globl _start
_start:
    mov $1,%ebx
    mov $56,%eax
    mov $0x10100,%edi
    xor %esi,%esi
    syscall
    cmp $-22,%rax
    jne fail
    mov $2,%ebx
    mov $61,%eax
    mov $-1,%edi
    xor %esi,%esi
    xor %edx,%edx
    xor %r10d,%r10d
    syscall
    cmp $-10,%rax
    jne fail
.macro invalid n,path,result
    mov $\n,%ebx
    mov $59,%eax
    mov $\path,%edi
    mov $args,%esi
    xor %edx,%edx
    syscall
    cmp $\result,%rax
    jne fail
.endm
    invalid 3,bad,-8
    invalid 4,note,-13
    invalid 5,1,-14
    mov $6,%ebx
    mov $15,%r12d
fill:
    mov $57,%eax
    syscall
    test %rax,%rax
    jz small_child
    js fail
    dec %r12d
    jnz fill
    mov $57,%eax
    syscall
    cmp $-11,%rax
    jne fail
    mov $7,%ebx
    mov $15,%r12d
collect:
    mov $61,%eax
    mov $-1,%edi
    mov $status,%esi
    xor %edx,%edx
    xor %r10d,%r10d
    syscall
    test %rax,%rax
    jle fail
    cmpl $256,status
    jne fail
    dec %r12d
    jnz collect
    mov $100,%r12d
repeat:
    mov $8,%ebx
    mov $57,%eax
    syscall
    test %rax,%rax
    js fail
    jz exec
    mov %rax,%rdi
    mov $61,%eax
    mov $status,%esi
    xor %edx,%edx
    xor %r10d,%r10d
    syscall
    test %rax,%rax
    jle fail
    cmpl $10752,status
    jne fail
    dec %r12d
    jnz repeat
    xor %ebx,%ebx
fail:
    mov %ebx,%edi
    mov $60,%eax
    syscall
    ud2
small_child:
    mov $1,%ebx
    jmp fail
exec:
    mov $59,%eax
    mov $cmd,%edi
    mov $args,%esi
    xor %edx,%edx
    syscall
    jmp fail
.section .note.GNU-stack,"",@progbits
