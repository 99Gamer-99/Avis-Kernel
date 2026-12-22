/* Real SIGUSR1 delivery on the caller's stack, then return to the syscall site. */
.section .rodata
.balign 8
action: .quad handler,0x04000000,restorer,0
mask: .quad 512
.bss
.balign 8
hits: .skip 8
previous: .skip 32
.text
.globl _start
.macro action_call step,sig,in,out,result
    mov $\step,%ebx
    mov $13,%eax
    mov $\sig,%edi
    mov $\in,%esi
    mov $\out,%edx
    mov $8,%r10d
    syscall
    cmp $\result,%rax
    jne finish
.endm
_start:
    action_call 1,10,action,previous,0
    action_call 2,9,action,0,-22
    action_call 3,10,0,previous,0
    cmpq $handler,previous
    jne finish
    mov $4,%ebx
    mov $14,%eax
    mov $1,%edi
    mov $mask,%esi
    xor %edx,%edx
    mov $8,%r10d
    syscall
    test %rax,%rax
    jnz finish
    mov %rsp,%r13
    mov $2,%r12d
again:
    mov $5,%ebx
    mov $39,%eax
    syscall
    mov %eax,%edi
    mov $10,%esi
    mov $62,%eax
    syscall
    test %rax,%rax
    jne finish
    cmp %r13,%rsp
    jne finish
    dec %r12d
    jnz again
    mov $6,%ebx
    cmpq $2,hits
    jne finish
    xor %ebx,%ebx
finish:
    mov %ebx,%edi
    mov $60,%eax
    syscall
    ud2
handler:
    cmp $10,%edi
    jne bad
    incq hits
    ret
bad:
    mov $7,%ebx
    jmp finish
restorer:
    mov $15,%eax
    syscall
    ud2
