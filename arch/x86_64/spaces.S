/* Resident kernel and one temporary supervisor-only construction window. */
.set WINDOW, 0x200000
.set UCODE, 0x40000000
.set UDATA, 0x40001000
.set UTOP,  0x40004000
.bss
.balign 4096
.globl scratch_pt, space_audit
scratch_pt: .skip 9*4096
space_audit: .skip 2*4*4096
.balign 16
.globl tss
tss: .skip 104

.text
/* SysV, no args, RAX = physical width in bits. Preserve RBX and RSP. */
.globl vm_width
.type vm_width,@function
vm_width:
    push %rbx
    mov $0x80000000,%eax
    cpuid
    cmp $0x80000008,%eax
    jb 1f
    mov $0x80000008,%eax
    cpuid
    movzbl %al,%eax
    pop %rbx
    ret
1:  xor %eax,%eax
    pop %rbx
    ret
.size vm_width,.-vm_width

/* SysV leaf. RDI = checked physical run (bitmap followed by PTs),
 * RSI = bitmap pages. IF clear. Map one PT at a time through WINDOW.
 * No identity alias for RAM, no user bit or executable leaf. */
.globl vm_metadata
.type vm_metadata,@function
vm_metadata:
    mov %rsi,%r8
    shl $12,%r8
    add %rdi,%r8
    or $3,%r8
    bts $63,%r8
    or $3,%rdi
    bts $63,%rdi
    movq $scratch_pt+3,pd+8(%rip)
    xor %ecx,%ecx
.Lmeta_pt:
    mov %r8,scratch_pt(%rip)
    invlpg WINDOW
    xor %eax,%eax
.Lmeta_leaf:
    xor %edx,%edx
    test %rsi,%rsi
    jz .Lmeta_store
    mov %rdi,%rdx
    add $4096,%rdi
    dec %rsi
.Lmeta_store:
    mov %rdx,WINDOW(,%rax,8)
    inc %eax
    cmp $512,%eax
    jb .Lmeta_leaf
    mov %r8,pd+128(,%rcx,8)
    add $4096,%r8
    inc %ecx
    test %rsi,%rsi
    jnz .Lmeta_pt
    movq $0,pd+8(%rip)
    movq $0,scratch_pt(%rip)
    mov $pml4,%eax
    mov %rax,%cr3
    ret
.size vm_metadata,.-vm_metadata
/* SysV: no input, EAX=0. Preserve RBX/RBP/R12-R15/RSP.
 * RSP%16=8, IF clear. Install TSS with emergency IST, then IDT. */
.globl vm_init
.type vm_init,@function
vm_init:
    movq $emergency_top, tss+36(%rip)
    mov $tss, %eax
    mov %ax, tss_desc+2(%rip)
    shr $16, %eax
    mov %al, tss_desc+4(%rip)
    mov %ah, tss_desc+7(%rip)
    movw $104, tss+102(%rip)     /* no user I/O bitmap */
    mov $40, %ax
    ltr %ax
    sub $8, %rsp
    call idt_init
    add $8, %rsp
    xor %eax, %eax
    ret
.size vm_init,.-vm_init

/* SysV leaf: RDI slot, RSI points to seven owned physical addresses,
 * RDX=0 create, 1 retire, 2 pattern test. RCX=fixture index.
 * EAX=0 or error. Preserve RBX/RBP/R12-R15/RSP.
 * Entry RSP%16=8, IF clear on host CR3. Map temporarily, wipe seven
 * frames, initialize or archive tables, then remove the writable alias. */
.globl vm_pages
.type vm_pages,@function
vm_pages:
    mov %rcx, %r11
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
    cmp $1, %rdx
    je .Lretire
    /* A previous synthetic owner fills all seven frames before release.
     * Check every byte on reallocation before the mandatory wipe. */
    movabs $0xa55aa55aa55aa55a, %rax
    mov $WINDOW, %edi
    mov $3584, %ecx
    test %rdx, %rdx
    jz .Ldirty
    rep stosq
    xor %eax, %eax
    jmp .Lunmap
.Ldirty:
    repe scasq
    jne .Lwipe_fail
    jmp 2f
.Lretire:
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
    shl $14, %r10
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
    mov %rax, WINDOW+12288+24    /* indices 2 and 4 stay absent */
    lea user_code(%rip), %rsi
    mov $WINDOW+16384, %edi
    mov $(user_end-user_code), %ecx
    rep movsb
    movq $0x6b6b, (%r10)
    add $8192-176, %r10
    mov %r11, 16(%r10)           /* R13 = fixture index */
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
    shl $14, %rax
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
    shl $14, %rdi
    add $user_stacks, %rdi
    cmpq $0x6b6b, (%rdi)
    jne 1f
    add $8192-176, %rdi
    cmp %rdx, %rdi
    jne 1f
    /* One fixed counter in the embedded fixture, never a user pointer.
     * IF is clear and the active root and privilege stack were checked. */
    stac
    mov UDATA, %rax
    clac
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

/* Embedded Ring 3 fixture, not a C call. RDI=slot, R13=case, aligned RSP.
 * No return or preserved GPRs. Check zero-fill, store a private counter,
 * checkpoint via INT 128, then attempt a forbidden operation (A) or exit (B). */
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
    stc
    std
    int $128
    jnc .Luser_fail
    pushfq
    pop %rdx
    cld
    test $0x400, %edx
    jz .Luser_fail
    pop %rsi
    cmp %rsi, UDATA
    jne .Luser_fail
    test %r12, %r12
    jnz 2f
    cmp $1, %r13
    je user_write_kernel
    cmp $2, %r13
    je user_read_kernel
    cmp $3, %r13
    je .Ldata
    cmp $4, %r13
    je .Ldown
    cmp $5, %r13
    je user_high
    cmp $6, %r13
    je .Lstack
    cmp $7, %r13
    je user_cli
user_fault:
    movb $0, UCODE
    jmp .Luser_fail
user_write_kernel:
    movb $1, page_state
    jmp .Luser_fail
user_read_kernel:
    movb page_state, %al
    jmp .Luser_fail
.Ldata:
    mov $UDATA+8, %eax
    jmp .Lexec
.Lstack:
    mov $UTOP-4096, %eax
.Lexec:
    movb $0xc3, (%rax)          /* RET if the NX bit is missing */
    call *%rax
    jmp .Luser_fail
.Ldown:
    mov $UTOP-4096, %esp
user_low:
    push %rsi
    jmp .Luser_fail
user_high:
    mov %rsi, (%rsp)
    jmp .Luser_fail
user_cli:
    cli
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
