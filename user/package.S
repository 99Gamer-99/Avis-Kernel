/* The payload is never started on the build host. All reads, mappings and
 * the final exec happen in ring 3 on Avis. */
.text
.globl main
main:
    push %r12
    mov %rsi,%r12
    xor %edi,%edi
    xor %esi,%esi
    call goose_init
    mov %r12,%rdi
    call package
    pop %r12
    test %rax,%rax
    jns .Ldone
    neg %rax
    mov %rax,%rsi
    call .Lmap
    test %rax,%rax
    js .Loom
    push %rax
    push %rsi
    sub $8,%rsp
    mov %rax,%rdi
    xor %edx,%edx
    xor %ecx,%ecx
    call workspace
    add $8,%rsp
    test %rax,%rax
    jns .Lfinish
    neg %rax
    mov %rax,%rsi
    call .Lmap
    pop %rcx
    pop %rdx
    test %rax,%rax
    js .Loom
    mov %rax,%rdi
    jmp workspace
.Lfinish:
    add $16,%rsp
.Ldone:
    ret
.Loom:
    mov $12,%eax
    ret
.Lmap:
    xor %edi,%edi
    mov $3,%edx
    mov $34,%r10d
    mov $-1,%r8
    xor %r9d,%r9d
    mov $9,%eax
    syscall
    ret

.globl pk_open,pk_read,pk_seek,pk_write,pk_exec
pk_open:
    mov $257,%eax
    mov $-100,%rdi
    lea .Linput(%rip),%rsi
    mov $0x80000,%edx
    xor %r10d,%r10d
    syscall
    ret
pk_read:
    xor %eax,%eax
    syscall
    ret
pk_write:
    mov $1,%eax
    syscall
    ret
pk_seek:
    mov $8,%eax
    syscall
    ret
pk_exec:
    mov %rdx,%r10
    xor %edx,%edx
    mov $0x4170,%eax
    syscall
    ret
/* Run an AppRun script only inside Avis. Keep every user argument a
 * separate string. No concatenation and no inherited host environment. */
.globl pk_shell
pk_shell:
    sub $176,%rsp
    lea .Lbash(%rip),%rax
    mov %rax,(%rsp)
    lea .Lcommand(%rip),%rax
    mov %rax,8(%rsp)
    mov %rdi,16(%rsp)
    lea .Lname(%rip),%rax
    mov %rax,24(%rsp)
    xor %ecx,%ecx
.Lnext:
    mov 8(%rsi,%rcx,8),%rax
    mov %rax,32(%rsp,%rcx,8)
    test %rax,%rax
    jz .Lenv
    inc %ecx
    cmp $13,%ecx
    jb .Lnext
    mov $-7,%rax
    jmp .Lreturn
.Lenv:
    lea .Ldir(%rip),%rax
    mov %rax,144(%rsp)
    lea .Limage(%rip),%rax
    mov %rax,152(%rsp)
    movq $0,160(%rsp)
    lea .Lbash(%rip),%rdi
    mov %rsp,%rsi
    lea 144(%rsp),%rdx
    mov $59,%eax
    syscall
.Lreturn:
    add $176,%rsp
    ret
.globl gs_rt_start_07e5b04d5a0e
gs_rt_start_07e5b04d5a0e:
    or 8(%rsp),%r9
    jnz gs_panic
    ret
.globl gs_abort,gs_panic,gs_abort_msg,gs_idxfail,gs_divfail
gs_abort:
gs_panic:
gs_abort_msg:
gs_idxfail:
gs_divfail:
    mov $125,%edi
    mov $60,%eax
    syscall
    ud2
.section .rodata
.Linput: .asciz "/input"
.Lbash: .asciz "/bash"
.Lcommand: .asciz "-c"
.Lname: .asciz "/AppRun"
.Ldir: .asciz "APPDIR=/"
.Limage: .asciz "APPIMAGE=/input"
.section .note.GNU-stack,"",@progbits
