/* Resident kernel and one temporary supervisor-only construction window. */
.set WINDOW, 0x200000
.set UCODE, 0x40000000
.set UDATA, 0x40001000
.set UTOP,  0x40004000
.bss
.balign 4096
.globl kernel_pt, scratch_pt, user_stacks, space_audit
kernel_pt: .skip 4096
scratch_pt: .skip 4096
user_stacks: .skip 2*8192
space_audit: .skip 2*4*4096
.balign 16
tss: .skip 104

.text
/* SysV leaf: no input, EAX=0 or 0xe401 without NX. Preserve RBX/RBP,
 * R12-R15/RSP. Entry RSP%16=8. IF clear. Split the low map, enable
 * supervisor WP and NX, install TSS and allow only INT 128 from CPL3. */
.globl vm_init
.type vm_init,@function
vm_init:
    push %rbx
    mov $0x80000001, %eax
    cpuid
    pop %rbx
    test $0x100000, %edx
    jz .Lno_nx
    mov $0xc0000080, %ecx
    rdmsr
    or $0x800, %eax
    wrmsr
    xor %ecx, %ecx
1:  mov %rcx, %rax
    shl $12, %rax
    or $1, %rax
    cmp $image_start, %rax
    jb 2f
    cmp $ro_start, %rax
    jb 3f
    cmp $rw_start, %rax
    jb 4f
2:  or $2, %rax
4:  bts $63, %rax
3:  mov %rax, kernel_pt(,%rcx,8)
    inc %ecx
    cmp $512, %ecx
    jb 1b
    movq $kernel_pt+3, pd(%rip)
    mov %cr3, %rax
    mov %rax, %cr3
    mov %cr0, %rax
    bts $16, %rax
    mov %rax, %cr0
    mov $tss, %eax
    mov %ax, tss_desc+2(%rip)
    shr $16, %eax
    mov %al, tss_desc+4(%rip)
    mov %ah, tss_desc+7(%rip)
    movw $104, tss+102(%rip)     /* no user I/O bitmap */
    mov $40, %ax
    ltr %ax
    movb $0xee, idt+128*16+5(%rip)
    xor %eax, %eax
    ret
.Lno_nx:
    mov $0xe401, %eax
    ret
.size vm_init,.-vm_init

/* SysV leaf: RDI slot, RSI points to seven owned physical addresses,
 * RDX=0 create, 1 retire. EAX=0 or error. Preserve RBX/RBP/R12-R15/RSP.
 * Entry RSP%16=8, IF clear on host CR3. Map temporarily, wipe seven
 * frames, initialize or archive tables, then remove the writable alias. */
.globl vm_pages
.type vm_pages,@function
vm_pages:
    mov %rdi, %r8
    mov %rsi, %r9
    xor %ecx, %ecx
1:  mov (%r9,%rcx,8), %rax
    or $3, %rax
    bts $63, %rax
    mov %rax, scratch_pt(,%rcx,8)
    inc %ecx
    cmp $7, %ecx
    jb 1b
    movq $scratch_pt+3, pd+8(%rip)
    mov $pml4, %eax
    mov %rax, %cr3
    test %rdx, %rdx
    jz 2f
    mov %r8, %rdi
    shl $14, %rdi
    add $space_audit, %rdi
    mov $WINDOW, %esi
    mov $2048, %ecx
    rep movsq
2:  mov $WINDOW, %edi
    xor %eax, %eax
    mov $3584, %ecx
    rep stosq
    mov $WINDOW, %edi
    mov $3584, %ecx
    repe scasq
    jne .Lwipe_fail
    mov %r8, %r10
    shl $13, %r10
    add $user_stacks, %r10
    mov %r10, %rdi
    mov $1024, %ecx
    rep stosq
    test %rdx, %rdx
    jnz .Lunmap
    /* PML4[0] -> PDPT. PDPT[0] is supervisor-only, [1] private. */
    mov 8(%r9), %rax
    or $7, %rax
    mov %rax, WINDOW
    movq $pd+3, WINDOW+4096
    mov 16(%r9), %rax
    or $7, %rax
    mov %rax, WINDOW+4096+8
    mov 24(%r9), %rax
    or $7, %rax
    mov %rax, WINDOW+8192
    mov 32(%r9), %rax
    or $5, %rax                  /* user RX */
    mov %rax, WINDOW+12288
    mov 40(%r9), %rax
    or $7, %rax
    bts $63, %rax
    mov %rax, WINDOW+12288+8
    mov 48(%r9), %rax
    or $7, %rax
    bts $63, %rax
    mov %rax, WINDOW+12288+24    /* leave index 2 unmapped */
    lea user_code(%rip), %rsi
    mov $WINDOW+16384, %edi
    mov $(user_end-user_code), %ecx
    rep movsb
    movq $0x6b6b, (%r10)
    add $8192-176, %r10
    mov %r8, 72(%r10)            /* RDI = slot */
    movq $UCODE, 136(%r10)
    movq $0x23, 144(%r10)
    movq $2, 152(%r10)
    movq $UTOP, 160(%r10)
    movq $0x1b, 168(%r10)
    xor %eax, %eax
.Lunmap:
    movq $0, pd+8(%rip)
    mov $pml4, %ecx
    mov %rcx, %cr3
    mov %eax, %edx
    xor %eax, %eax
    mov $scratch_pt, %edi
    mov $7, %ecx
    rep stosq
    mov %edx, %eax
    ret
.Lwipe_fail:
    mov $0xe402, %eax
    jmp .Lunmap
.size vm_pages,.-vm_pages

/* SysV leaf: RDI slot, RSI physical root. RAX=interrupt frame.
 * Preserve RBX/RBP/R12-R15/RSP, entry RSP%16=8. IF clear. Set RSP0/CR3. */
.globl vm_enter
.type vm_enter,@function
vm_enter:
    mov %rdi, %rax
    shl $13, %rax
    add $user_stacks+8192, %rax
    mov %rax, tss+4(%rip)
    sub $176, %rax
    mov %rsi, %cr3
    ret
.size vm_enter,.-vm_enter

/* SysV leaf: RDI slot, RSI physical root, RDX trap frame. RAX=private
 * counter or -1. Preserve RBX/RBP/R12-R15/RSP, entry RSP%16=8.
 * Verify active CR3 and privilege stack, restore host CR3 with IF clear. */
.globl vm_leave
.type vm_leave,@function
vm_leave:
    mov $-1, %rax
    mov %cr3, %rcx
    cmp %rcx, %rsi
    jne 1f
    shl $13, %rdi
    add $user_stacks, %rdi
    cmpq $0x6b6b, (%rdi)
    jne 1f
    add $8192-176, %rdi
    cmp %rdx, %rdi
    jne 1f
    mov UDATA, %rax
1:  mov $pml4, %ecx
    mov %rcx, %cr3
    movq $0, tss+4(%rip)
    ret
.size vm_leave,.-vm_leave

/* SysV: no args/result. Entry RSP%16=8. INT 49 preserves all GPRs
 * and RSP. Goose selects the user frame and later resumes this host. */
.globl user_dispatch
.type user_dispatch,@function
user_dispatch:
    int $49
    ret
.size user_dispatch,.-user_dispatch

/* Embedded Ring 3 fixture, not a C call. RDI=slot, aligned private RSP.
 * No return or preserved GPRs. Check zero-fill, store a private counter,
 * checkpoint via INT 128, then attempt a denied write (A) or exit (B). */
.globl user_code, user_fault, user_end
user_code:
    mov %rdi, %r12
    xor %eax, %eax
    mov $UDATA, %edi
    mov $512, %ecx
    repe scasq
    jne .Luser_fail
    mov $UTOP-4096, %edi
    mov $512, %ecx
    repe scasq
    jne .Luser_fail
    mov $1, %esi
    test %r12, %r12
    jnz 1f
    mov $42, %esi
1:  mov %rsi, UDATA
    push %rsi
    mov $1, %eax
    int $128
    pop %rsi
    cmp %rsi, UDATA
    jne .Luser_fail
    test %r12, %r12
    jnz 2f
user_fault:
    movb $0, UCODE
    jmp .Luser_fail
2:  incq UDATA
    mov UDATA, %rsi
    mov $2, %eax
    int $128
.Luser_fail:
    xor %eax, %eax
    int $128
    ud2
user_end:
.section .note.GNU-stack,"",@progbits
