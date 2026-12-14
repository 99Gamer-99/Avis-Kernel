.text
/* SysV: RDI:RSI = stack base:length (aligned top, >= 80 bytes),
 * RDX = slot, RCX = &saved_sp[slot], R8 = &boot_sp. RAX = initial RSP.
 * Preserve RBX, RBP, R12-R15 and RSP. Entry RSP%16=8, leaf.
 * Write the first frame and a private counter below the new stack top.
 * The stack and both saved-SP locations must outlive all switches. */
.globl context_init
.type context_init, @function
context_init:
    lea -72(%rdi,%rsi), %rax
    mov %rdi,  0(%rax)            /* R15: stack base */
    mov %r8,   8(%rax)            /* R14: &boot_sp */
    mov %rcx, 16(%rax)            /* R13: &saved_sp[slot] */
    mov %rdx, 24(%rax)            /* R12: slot */
    movq $0,  32(%rax)            /* RBP */
    mov %rsi, 40(%rax)            /* RBX: stack length */
    lea .Lstep(%rip), %rdx
    mov %rdx, 48(%rax)            /* return address */
    movq $0,  56(%rax)            /* counter, 8 more bytes for alignment */
    ret
.size context_init, .-context_init

/* Internal continuation, not a C entry. Frame above supplies the registers.
 * RSP = top - 16 before each call. Goose returns the chosen RSP in RAX.
 * Finish each export before entering the next one on another stack. */
.Lstep:
    mov %r12, %rdi
    mov %rsp, %rsi
    mov (%r14), %rdx
    mov %r15, %rcx
    mov %rbx, %r8
    call avis_step
    mov %r13, %rdi
    mov %rax, %rsi
    call context_switch
    jmp .Lstep

/* SysV: RDI = &old_sp, RSI = new_sp. No result. Preserve RBX, RBP,
 * R12-R15 and RSP per context. Entry and saved RSP%16=8, after ret 0.
 * Store the outgoing frame and RSP, load the target frame and return
 * there. The caller resumes only when switched back. Interrupts stay off. */
.globl context_switch
.type context_switch, @function
context_switch:
    push %rbx
    push %rbp
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rsp, (%rdi)
    mov %rsi, %rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    ret
.size context_switch, .-context_switch

.section .note.GNU-stack,"",@progbits
