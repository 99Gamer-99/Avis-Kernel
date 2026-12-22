/* Same static image on Linux and Avis. No fixed task IDs or clock epoch. */
.section .rodata
name: .asciz "thread-time"
link: .asciz "/proc/self/exe"
missing: .asciz "no-such-app"
arg: .asciz "replaced"
.balign 8
args: .quad name,arg,0
zero: .quad 0,0
short: .quad 0,20000000
limit: .quad 0,400000000
bad: .quad 0,1000000000
.bss
.balign 4096
stack: .skip 8192
top:
word: .skip 4
status: .skip 4
before: .skip 16
after: .skip 16
target: .skip 512
.text
.globl _start
.macro check id,n,a,b,c,d,want
    mov $\id,%ebx
    mov $\n,%eax
    mov $\a,%rdi
    mov $\b,%rsi
    mov $\c,%rdx
    mov $\d,%r10
    mov $1,%r9d
    syscall
    cmp $\want,%rax
    jne finish
.endm
_start:
    cmpq $2,(%rsp)
    jne fresh
    mov 16(%rsp),%rax
    cmpb $114,(%rax)
    je replaced
fresh:
    check 1,202,word,128,0,bad,-22
    check 2,202,word,128,0,1,-14
    check 3,202,word,128,1,short,-11
    check 4,202,word,137,0,zero,-110
    check 5,202,word,393,0,zero,-110
    check 6,228,1,before,0,0,0
    check 7,202,word,128,0,short,-110
    check 8,228,1,after,0,0,0
    mov after,%rax
    sub before,%rax
    imul $1000000000,%rax
    add after+8,%rax
    sub before+8,%rax
    cmp $20000000,%rax
    jl finish
    mov $9,%ebx
    mov $56,%eax
    mov $0x10f00,%edi
    mov $top,%esi
    syscall
    test %rax,%rax
    jz helper
    js finish
    # Only an actual FUTEX_WAKE by the helper can return success.
    check 10,202,word,128,0,limit,0
    check 11,35,short,0,0,0,0
    mov $12,%ebx
    mov $9,%eax
    xor %edi,%edi
    mov $4096,%esi
    mov $3,%edx
    mov $0x22,%r10d
    mov $-1,%r8
    xor %r9d,%r9d
    syscall
    test %rax,%rax
    jle finish
    mov %rax,%rdi
    mov $13,%ebx
    mov $10,%eax
    mov $1,%edx
    syscall
    test %rax,%rax
    jne finish
    mov $14,%ebx
    mov $11,%eax
    syscall
    test %rax,%rax
    jne finish
    check 15,59,missing,args,0,0,-2
    mov $16,%ebx
    mov $57,%eax
    syscall
    test %rax,%rax
    jz child
    js finish
    mov %rax,%rdi
    mov $17,%ebx
    mov $61,%eax
    mov $status,%esi
    xor %edx,%edx
    xor %r10d,%r10d
    syscall
    cmp %rdi,%rax
    jne finish
    cmpl $0x2500,status
    jne finish
    cmpl $0,word
    jne finish
    mov $18,%ebx
    mov $59,%eax
    mov $name,%edi
    mov $args,%esi
    xor %edx,%edx
    syscall
    jmp finish
helper:
    check 19,230,1,0,short,0,0
    check 24,202,status,128,0,short,-110
wake:
    mov $202,%eax
    mov $word,%edi
    mov $129,%esi
    mov $1,%edx
    syscall
    test %rax,%rax
    js finish
    jz wake
    # Remain live during the failed exec, fork, wait4 and final exec.
    check 20,202,word,128,0,0,0
    jmp finish
child:
    mov $21,%ebx
    mov $39,%eax
    syscall
    mov %rax,%r12
    mov $186,%eax
    syscall
    cmp %r12,%rax
    jne finish
    check 22,35,short,0,0,0,0
    movl $99,word
    mov $37,%ebx
    jmp finish
replaced:
    mov $23,%ebx
    mov $89,%eax
    mov $link,%edi
    mov $target,%esi
    mov $512,%edx
    syscall
    cmp $12,%rax
    jl finish
    cmp $512,%rax
    jae finish
    lea target-12(%rax),%rdi
    cmpb $47,(%rdi)
    jne finish
    inc %rdi
    mov $name,%esi
    mov $11,%ecx
    repe cmpsb
    jne finish
    xor %ebx,%ebx
finish:
    mov %ebx,%edi
    mov $231,%eax
    syscall
    ud2
.section .note.GNU-stack,"",@progbits
