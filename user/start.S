/* The console has no dynamic runtime, heap, libc or kernel privilege. */
.text
.globl _start
_start:
    xor %ebp,%ebp
    and $-16,%rsp
    xor %edi,%edi
    xor %esi,%esi
    call goose_init
    xor %edi,%edi
    cmpq $2,(%rsp)
    jne 1f
    mov 16(%rsp),%rax
    cmpw $64,(%rax)
    sete %dil
1:
#ifdef AVIS_LOGIN
    call login_shell
#else
    call shell
#endif
    mov %rax,%rdi
    jmp .Lexit

.globl gs_abort,gs_panic,gs_abort_msg,gs_idxfail
gs_abort:
.globl gs_divfail
gs_divfail:
gs_panic:
gs_abort_msg:
gs_idxfail:
    mov $125,%edi
.Lexit:
    mov $60,%eax
    syscall
    ud2

/* SysV to the x86-64 user syscall convention. */
.globl sh_call,sh_ptr
sh_call:
    mov %rdi,%rax
    mov %rsi,%rdi
    mov %rdx,%rsi
    mov %rcx,%rdx
    mov %r8,%r10
    syscall
    ret
sh_ptr:
    mov %rdi,%rax
    ret

.globl memset
memset:
    mov %rdi,%r8
    mov %esi,%eax
    mov %rdx,%rcx
    rep stosb
    mov %r8,%rax
    ret
.section .note.GNU-stack,"",@progbits

/* Goose uses a single descriptor, no data-stack regions. */
.bss
.balign 128
descriptor: .skip 128
claimed: .byte 0
.text
.globl gs_rt_start_07e5b04d5a0e
gs_rt_start_07e5b04d5a0e:
    or 8(%rsp),%r9
    jnz gs_panic
    ret
.globl aligned_alloc
aligned_alloc:
    cmp $128,%rdi
    jne gs_panic
    cmp $128,%rsi
    jne gs_panic
    cmpb $0,claimed(%rip)
    jne gs_panic
    movb $1,claimed(%rip)
    lea descriptor(%rip),%rax
    ret

/* Pass the location and length of the local static example to Goose. */
.globl sh_sample,sh_size
sh_sample:
    lea .Lsample(%rip),%rax
    ret
sh_size:
    mov $(.Lend-.Lsample),%eax
    ret
.section .rodata
.Lsample: .incbin "build/hello-static"
.Lend:
