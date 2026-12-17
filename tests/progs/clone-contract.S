/* Exec preserves only non-CLOEXEC descriptors, resets FS and MXCSR.
 * With "adopt", PID 1 must also wait for a reparented grandchild. */
.section .rodata
self: .asciz "clone-contract"
child: .asciz "child"
bad: .asciz "bad"
note: .asciz "note"
.align 8
args: .quad self,child,0
many: .rept 17
.quad self
.endr
.quad 0
dirty: .long 0x3f80
.bss
.align 8
area: .skip 32
.text
.globl _start
_start:
    mov $1,%ebx
    cmpq $2,(%rsp)
    jne parent
    mov 16(%rsp),%rax
    cmpb $'c',(%rax)
    je after
parent:
.macro call n,a,b,c,res
    mov $\n,%eax
    mov $\a,%rdi
    mov $\b,%rsi
    mov $\c,%rdx
    xor %r10d,%r10d
    syscall
    cmp $\res,%rax
    jne fail
.endm
    call 257,-100,note,0x80000,3
    call 257,-100,note,0,4
    mov $2,%ebx
    cmpq $1,(%rsp)
    je native
    call 59,self,many,0,-7
native:
    call 59,self,1,0,-14
    mov $3,%ebx
    movq $17,area+16
    mov $57,%eax
    syscall
    test %rax,%rax
    js fail
    jz launch
    mov %rax,%rdi
    callwait:
    mov $61,%eax
    mov $area,%esi
    xor %edx,%edx
    xor %r10d,%r10d
    syscall
    cmp %rax,%rdi
    jne fail
    mov $4,%ebx
    cmpq $17,area+16
    jne fail
    cmpl $0,area
    je adopted
    mov area,%ebx
    shr $8,%ebx
    test %ebx,%ebx
    jnz fail
    mov $5,%ebx
    jmp fail
launch:
    mov $15,%ebx
    cmpq $17,area+16
    jne fail
    movq $18,area+16
    mov $6,%ebx
    call 158,0x1002,area,0,0
    ldmxcsr dirty
    call 59,bad,args,0,-8
    call 158,0x1003,area,0,0
    cmpq $area,area
    jne fail
    stmxcsr area
    cmpl $0x3f80,area
    jne fail
    mov $7,%ebx
    mov $59,%eax
    mov $self,%edi
    mov $args,%esi
    xor %edx,%edx
    syscall
    jmp fail
after:
    mov $8,%ebx
    call 3,3,0,0,-9
    mov $9,%ebx
    call 0,4,area,1,1
    cmpb $'t',area
    jne fail
    mov $10,%ebx
    call 158,0x1003,area,0,0
    cmpq $0,area
    jne fail
    mov $11,%ebx
    stmxcsr area
    cmpl $0x1f80,area
    jne fail
    jmp ok
adopted:
    mov $12,%ebx
    call 3,3,0,0,0
    call 3,4,0,0,0
    cmpq $1,(%rsp)
    je ok
    mov $13,%ebx
    mov $57,%eax
    syscall
    test %rax,%rax
    js fail
    jz middle
    mov %rax,%rdi
    mov $61,%eax
    mov $area,%esi
    xor %edx,%edx
    xor %r10d,%r10d
    syscall
    cmp %rax,%rdi
    jne fail
    cmpl $0,area
    jne fail
    mov $14,%ebx
    mov $61,%eax
    mov $-1,%rdi
    mov $area,%esi
    xor %edx,%edx
    xor %r10d,%r10d
    syscall
    test %rax,%rax
    jle fail
    cmpl $10752,area
    jne fail
    call 61,-1,0,1,-10
ok:
    xor %ebx,%ebx
fail:
    mov %ebx,%edi
    mov $60,%eax
    syscall
    ud2
middle:
    mov $57,%eax
    syscall
    test %rax,%rax
    js fail
    jnz ok
    mov $42,%ebx
    jmp fail
.section .note.GNU-stack,"",@progbits
