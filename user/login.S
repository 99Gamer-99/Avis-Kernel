/* Monocypher 4.0.3 SysV ABI. Work memory is anonymous and temporary.
 * config = {Argon2id, 12288 KiB, 3 passes, 1 lane}.
 * inputs = {pass, salt, pass_size, 16}. No extra input or key. */
.text
.globl login_kdf
login_kdf:
    push %rbx
    sub $80,%rsp
    mov %rdi,48(%rsp)
    mov %rsi,(%rsp)
    mov %rdx,16(%rsp)
    mov %rcx,8(%rsp)
    movl $16,20(%rsp)
    xor %edi,%edi
    mov $12582912,%esi
    mov $3,%edx
    mov $34,%r10d
    mov $-1,%r8
    xor %r9d,%r9d
    mov $9,%eax
    syscall
    test %rax,%rax
    js .Ldone
    mov %rax,%rbx
    mov %rax,%rdx
    mov 48(%rsp),%rdi
    mov $32,%esi
    movabs $0x0000300000000002,%rcx
    movabs $0x0000000100000003,%r8
    xor %eax,%eax
    mov %rax,24(%rsp)
    mov %rax,32(%rsp)
    mov %rax,40(%rsp)
    call crypto_argon2
    mov %rbx,%rdi
    mov $12582912,%esi
    mov $11,%eax
    syscall
.Ldone:
    add $80,%rsp
    pop %rbx
    ret

/* Header[56], nonce[24], MAC[16], encrypted profiles[800]. */
.globl seal_profiles,open_profiles
seal_profiles:
    lea crypto_aead_lock(%rip),%rax
    lea 96(%rdi),%r9
    mov %rsi,%r10
    jmp .Lbox
open_profiles:
    lea crypto_aead_unlock(%rip),%rax
    mov %rsi,%r9
    lea 96(%rdi),%r10
.Lbox:
    sub $8,%rsp
    push $800
    push %r10
    mov %rdi,%r8
    lea 56(%rdi),%rcx
    lea 80(%rdi),%rsi
    mov %r9,%rdi
    mov $56,%r9d
    call *%rax
    add $24,%rsp
    cltq
    ret

/* The QR encoder slides a small overlapping array left by one byte. */
.globl memmove,memcpy
memmove:
memcpy:
    mov %rdi,%rax
    mov %rdx,%rcx
    test %rcx,%rcx
    jz 1f
    cmp %rsi,%rdi
    jbe 2f
3:  dec %rcx
    mov (%rsi,%rcx),%r8b
    mov %r8b,(%rdi,%rcx)
    jnz 3b
    ret
2:  rep movsb
1:  ret
.section .note.GNU-stack,"",@progbits
.text
.globl abs,labs
abs:
    movslq %edi,%rdi
labs:
    mov %rdi,%rax
    neg %rax
    cmovs %rdi,%rax
    ret
