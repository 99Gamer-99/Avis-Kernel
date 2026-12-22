/* BSP syscall owner. No user addresses are used as a kernel stack or copy source. */
.bss
.balign 8
app_host: .quad 0
.globl app_root
app_root: .quad 0
app_parallel: .long 0
app_rsp:  .quad 0
.globl app_base_ticks,disk_ticks_left
app_base_ticks: .quad 0
disk_ticks_left: .quad 0
app_cr0: .quad 0
app_cr4: .quad 0
host_fs: .quad 0
.balign 16
host_fp: .skip 512
app_fp: .skip 512
.balign 4096
module_pt: .skip 9*4096
fs_pt: .skip 8192
vm_pt: .skip 9*4096
tmp_pt: .skip 8*4096
work_pt: .skip 4096
.globl proc_store
.set proc_store, 172*0x200000
.section .rodata
.balign 16
clean_fp:
    .short 0x037f
    .zero 22
    .long 0x1f80
    .zero 484
.bss
.globl app_running, app_deferred
app_deferred: .quad 0
app_running: .byte 0
.text

/* SysV leaf. RDI=first physical byte, RSI=exclusive end or 0 to close.
 * Void, preserve RBX/RBP/R12..15/RSP, RSP%16=8. IF=0. Goose validated RAM
 * and length. Expose only its covering pages under host PD[144..152], RO/NX. */
.globl module_window
.type module_window,@function
module_window:
    .irp d,144,145,146,147,148,149,150,151,152
        movq $0,pd+8*\d(%rip)
    .endr
    mov %rdi, %rdx
    lea module_pt(%rip), %rdi
    mov $4608,%ecx
    xor %eax, %eax
    rep stosq
    test %rsi, %rsi
    jz 2f
    and $-4096, %rdx
1:  mov %rdx, %rax
    bts $63, %rax
    inc %rax
    mov %rax, module_pt(,%rcx,8)
    inc %ecx
    add $4096, %rdx
    cmp %rsi, %rdx
    jb 1b
    movq $module_pt+1, pd+144*8(%rip)
    lea module_pt+1(%rip),%rax
    .irp d,1,2,3,4,5,6,7,8
        cmp $512*\d,%ecx
        jbe 2f
        add $4096,%rax
        mov %rax,pd+8*(144+\d)(%rip)
    .endr
2:  lea pml4(%rip), %rax
    mov %rax, %cr3
    ret
.size module_window,.-module_window

/* RDI=1 retains validated module PTEs at 306 MiB, 0 closes the alias.
 * SysV leaf, void, RSP%16=8, callee-saved registers unchanged. Host only. */
.globl fs_window
.type fs_window,@function
fs_window:
    movq $0,pd+153*8(%rip)
    movq $0,pd+154*8(%rip)
    test %rdi,%rdi
    lea fs_pt(%rip), %rdi
    mov $1024,%ecx
    jz .Lfs_clear
    lea module_pt(%rip), %rsi
    rep movsq
    movq $fs_pt+1,pd+153*8(%rip)
    movq $fs_pt+4097,pd+154*8(%rip)
    jmp .Lfs_flush
.Lfs_clear:
    xor %eax,%eax
    rep stosq
.Lfs_flush:
    lea pml4(%rip), %rax
    mov %rax,%cr3
    ret
.size fs_window,.-fs_window

/* Supervisor-only PD[155..163]. Slot zero opens first and closes last.
 * SysV leaf, RDI=slot, RSI=page or zero. Clobbers RAX,RCX,RDX. */
.globl vm_alias
.type vm_alias,@function
vm_alias:
    cmp $4608,%rdi
    jae .Lalias_error
    test %rsi,%rsi
    jz .Lunmap_vm
    or $3,%rsi
    bts $63,%rsi
    cmpq $0,pd+155*8(%rip)
    jne .Lwrite_vm
    lea vm_pt+3(%rip), %rax
    xor %ecx,%ecx
1:  mov %rax,pd+155*8(,%rcx,8)
    add $4096,%rax
    inc %ecx
    cmp $9,%ecx
    jb 1b
    jmp .Lwrite_vm
.Lunmap_vm:
    test %rdi,%rdi
    jnz .Lwrite_vm
    mov $9,%ecx
2:  movq $0,pd+154*8(,%rcx,8)
    loop 2b
.Lwrite_vm:
    mov %rsi,vm_pt(,%rdi,8)
    lea pml4(%rip), %rax
    mov %rax,%cr3
    ret
.Lalias_error:
    ud2
.size vm_alias,.-vm_alias

/* SysV leaf. Slots 0..4095 are tmp / AD03 staging. Slots 4096..4607
 * hold the process workspace. RDI=slot, RSI=physical page or zero.
 * Open in ascending and remove in descending order. Return the old PFN
 * address (without NX or hardware access bits). Never mapped in user CR3. */
.globl tmp_alias
.type tmp_alias,@function
tmp_alias:
    cmp $4608,%rdi
    jae .Lalias_error
    mov tmp_pt(,%rdi,8),%rax
    btr $63,%rax
    and $-4096,%rax
    mov %rdi,%rcx
    shr $9,%rcx
    test %rsi,%rsi
    jz 1f
    or $3,%rsi
    bts $63,%rsi
    mov %rcx,%rdx
    shl $12,%rdx
    add $tmp_pt+3,%rdx
    mov %rdx,pd+164*8(,%rcx,8)
    jmp 2f
1:  test $511,%edi
    jnz 2f
    movq $0,pd+164*8(,%rcx,8)
2:  mov %rsi,tmp_pt(,%rdi,8)
    mov %cr3,%rdx
    mov %rdx,%cr3
    ret
.size tmp_alias,.-tmp_alias

/* SysV leaves. RDI=owned supervisor page. RSP%16=8, preserve RBX,
 * RBP,R12..15,RSP. DF clear. Write 4096 zero bytes, or verify all 512
 * words without writing. vm_zero is void, vm_clean returns RAX=1 if clean. */
.globl vm_zero
.type vm_zero,@function
vm_zero:
    xor %eax,%eax
    mov $512,%ecx
    rep stosq
    ret
.size vm_zero,.-vm_zero
.globl vm_clean
.type vm_clean,@function
vm_clean:
    xor %eax,%eax
    mov $512,%ecx
    repe scasq
    sete %al
    ret
.size vm_clean,.-vm_clean

/* SysV leaves: RSP%16=8. Preserve RBX, RBP, R12..15 and RSP. Void.
 * proc_copy: RDI=dest, RSI=source supervisor pages, non-overlapping.
 * proc_save: RDI=512 byte destination. proc_select: RDI=source,
 * RSI=new physical root. The CR3 change is deferred to app_resume. */
.globl proc_copy
.type proc_copy,@function
proc_copy:
    mov $512,%ecx
    rep movsq
    ret
.size proc_copy,.-proc_copy
.globl proc_save
.type proc_save,@function
proc_save:
    lea app_fp(%rip), %rsi
    mov $64,%ecx
    rep movsq
    ret
.size proc_save,.-proc_save
.globl proc_select
.type proc_select,@function
proc_select:
    mov %rsi,app_root(%rip)
    mov %rdi,%rsi
    lea app_fp(%rip), %rdi
    mov $64,%ecx
    rep movsq
    ret
.size proc_select,.-proc_select

/* SysV leaf. RDI=validated root, void. RSP%16=8, preserve RBX, RBP,
 * R12..15, RSP. Reset user FP image, select root for app_resume. */
.globl proc_exec
.type proc_exec,@function
proc_exec:
    mov %rdi,app_root(%rip)
    mov $clean_fp,%esi
    lea app_fp(%rip), %rdi
    mov $64,%ecx
    rep movsq
    ret
.size proc_exec,.-proc_exec

/* SysV leaf. RDI=validated user FS base, void. RSP%16=8, preserve
 * RBX/RBP/R12..15/RSP. Update IA32_FS_BASE for the only live process. */
.globl app_set_fs
.type app_set_fs,@function
app_set_fs:
    mov %rdi, %rax
    mov %rdi, %rdx
    shr $32, %rdx
    mov $0xc0000100, %ecx
    wrmsr
    ret
.size app_set_fs,.-app_set_fs

/* SysV leaf. No input, RAX=current FS base. RSP%16=8, preserve
 * RBX/RBP/R12..15/RSP. Read IA32_FS_BASE without changing user state. */
.globl app_get_fs
.type app_get_fs,@function
app_get_fs:
    mov $0xc0000100, %ecx
    rdmsr
    shl $32, %rdx
    or %rdx, %rax
    ret
.size app_get_fs,.-app_get_fs

/* SysV leaf. RDI/RDX/RCX/R8/R9=1024-PFN banks, RSI=count (0 closes), void.
 * Preserve RBX/RBP/R12..15/RSP, RSP%16=8. Host root only. Nested ticks defer.
 * Replace the temporary supervisor RW/NX mapping, invalidate via CR3. */
.globl app_window
.type app_window,@function
app_window:
    cmp $4190,%rsi
    ja .Lalias_error
    .irp d,1,2,3,4,5,6,7,8,9
        movq $0,pd+8*\d(%rip)
    .endr
    mov %rdi,%r10
    mov %rcx,%r11
    lea scratch_pt(%rip), %rdi
    mov $4608, %ecx
    xor %eax, %eax
    rep stosq
    test %rsi, %rsi
    jz 2f
1:  cmp $1024,%ecx
    jne 3f
    mov %rdx,%r10
3:  cmp $2048,%ecx
    jne 4f
    mov %r11,%r10
4:  cmp $3072,%ecx
    jne 5f
    mov %r8,%r10
5:  cmp $4096,%ecx
    jne 6f
    mov %r9,%r10
6:  mov %ecx,%edi
    and $1023,%edi
    mov (%r10,%rdi,4),%eax
    shl $12,%rax
    or $3, %rax
    bts $63, %rax
    mov %rax, scratch_pt(,%rcx,8)
    inc %ecx
    cmp %rsi, %rcx
    jb 1b
    lea scratch_pt+3(%rip),%rax
    .irp d,0,1,2,3,4,5,6,7,8
        mov %rax,pd+8*(1+\d)(%rip)
        add $4096,%rax
    .endr
2:  lea pml4(%rip), %rax
    mov %rax, %cr3
    ret
.size app_window,.-app_window

/* SysV. RDI points to {root,entry,user SP,kernel PT,slot}, void.
 * Preserve RBX/RBP/R12..15/RSP, RSP%16=8. IF clear at both boundaries.
 * Install SCE/STAR/LSTAR/FMASK, TSS.RSP0 and private CR3. Transfer through
 * irq_restore. Return only on death, after switching to the host stack. */
.globl app_run
.type app_run,@function
app_run:
    .irp reg,rbx,rbp,r12,r13,r14,r15
        push %\reg
    .endr
    mov %rsp, app_host(%rip)
    mov %rdi, %rbx
    mov (%rbx), %rax
    mov %rax, app_root(%rip)
    mov 32(%rbx), %rax
    shl $14, %rax
    add $user_stacks+8192, %rax
    mov %rax, tss+4(%rip)
    mov %rax, %rsp
    mov %cr0, %rax
    mov %rax, app_cr0(%rip)
    and $-13, %rax               /* EM=TS=0 */
    mov %rax, %cr0
    mov %cr4, %rax
    mov %rax, app_cr4(%rip)
    and $-262145, %rax           /* no OSXSAVE */
    or $0x600, %rax              /* OSFXSR, OSXMMEXCPT */
    mov %rax, %cr4
    fxsave64 host_fp(%rip)
    fxrstor64 clean_fp(%rip)
    fxsave64 app_fp(%rip)
    call app_get_fs
    mov %rax, host_fs(%rip)
    xor %edi, %edi
    call app_set_fs
    mov $0xc0000081, %ecx
    xor %eax, %eax
    mov $0x00100008, %edx
    wrmsr
    inc %ecx
    mov $app_syscall, %eax
    xor %edx, %edx
    wrmsr
    mov $0xc0000084, %ecx
    mov $0x47700, %eax           /* TF IF DF IOPL NT AC */
    wrmsr
    mov $0xc0000080, %ecx
    rdmsr
    or $1, %eax
    wrmsr
    mov irq_ticks(%rip), %rax
    mov %rax, app_base_ticks(%rip)
    movq $400,disk_ticks_left(%rip)
    movb $1, app_running(%rip)
    mov $1, %edi
    call timer_gate
    sub $176, %rsp
    mov %rsp, %rdi
    xor %eax, %eax
    mov $22, %ecx
    rep stosq
    mov 8(%rbx), %rax
    mov %rax, 136(%rsp)
    movq $0x23, 144(%rsp)
    movq $0x202, 152(%rsp)
    mov 16(%rbx), %rax
    mov %rax, 160(%rsp)
    movq $0x1b, 168(%rsp)
/* Internal return. RSP%16=0 at the 22-word frame. Switch to user CR3,
 * restore saved GPRs (including result RAX) and CPU state. No C return. */
.globl app_resume
app_resume:
    cmpq $257,120(%rsp)
    jne .Lprepare
    movq $256,120(%rsp)
    jmp .Lhost_entry
.Lprepare:
    cmpl $0,ap_online(%rip)
    je .Lserial
    mov $proc_store,%edi
    mov $(19*36864+289*512),%esi
    mov $0x200000,%edx
    mov $0x15800000,%ecx
    call avis_parallel
    cmp $2,%eax
    jne .Llaunched
    movq $14,120(%rsp)
    movq $0,128(%rsp)
    jmp .Lhost_entry
.Llaunched:
    mov %eax,app_parallel(%rip)
.Lserial:
    fxrstor64 app_fp(%rip)
    mov app_root(%rip), %rax
    mov %rax, %cr3
    .globl app_user_return
app_user_return:
    jmp irq_restore
.size app_run,.-app_run

/* LSTAR, not a C call. RAX=number, RDI/RSI/RDX/R10/R8/R9=args.
 * RCX/R11 hold hardware return RIP/RFLAGS. FMASK clears IF and DF.
 * Switch before the first push. Build an aligned 22-qword trap frame.
 * Restore all post-SYSCALL registers except result RAX via iretq, or retire. */
.globl app_syscall
.type app_syscall,@function
app_syscall:
    mov %rsp, app_rsp(%rip)
    mov tss+4(%rip), %rsp
    pushq $0x1b
    pushq app_rsp(%rip)
    push %r11
    pushq $0x23
    push %rcx
    pushq $0
    pushq $256
    .irp reg,rax,rbx,rcx,rdx,rsi,rdi,rbp,r8,r9,r10,r11,r12,r13,r14,r15
        push %\reg
    .endr
.size app_syscall,.-app_syscall

/* Internal tail entry, RSP%16=0 points to saved GPRs and CPU frame.
 * No C return. Restore via app_resume or return to the saved app_run caller.
 * Switch to host CR3. During a syscall IRQ0 may only set the pending bit.
 * Consume it once the first Goose export has fully returned. */
.globl app_trap
.type app_trap,@function
app_trap:
    fxsave64 app_fp(%rip)
.Lhost_entry:
    fxrstor64 clean_fp(%rip)
    lea pml4(%rip), %rax
    mov %rax, %cr3
    cmpl $0,app_parallel(%rip)
    je .Lsolo
    call ap_join
    movl $0,app_parallel(%rip)
    mov $proc_store,%edi
    mov $(19*36864+289*512),%esi
    mov $0x200000,%edx
    mov $0x15800000,%ecx
    call avis_collect
    test %eax,%eax
    jz .Lsolo
    mov %rax,120(%rsp)
    movq $0,128(%rsp)
.Lsolo:
    mov %rsp, %rdi
    mov $22, %esi
    mov $0x200000, %edx
    mov $0x15800000, %ecx
    mov irq_ticks(%rip), %r8
    sub app_base_ticks(%rip), %r8
    movb $1, goose_active(%rip)
    cmpq $256, 120(%rsp)
    jne 1f
    sti
1:  /* Last two-word slice is passed on stack, one GPR remains. */
    pushq $(19*36864+289*512)
    pushq $proc_store
    pushq page_count(%rip)
    pushq $page_state
    call avis_app_event
    cli
    add $32, %rsp
    movb $0, goose_active(%rip)
    cmpb $0, irq_pending(%rip)
    jne .Ldeferred
    cmp $2,%eax
    jne 2f
    jmp .Laccount
.Ldeferred:
    movb $0, irq_pending(%rip)
    incq app_deferred(%rip)
    cmp $1,%eax
    je .Ldone
.Laccount:
    mov %eax,%r9d
    mov irq_ticks(%rip), %rdi
    sub app_base_ticks(%rip), %rdi
    movb $1, goose_active(%rip)
    /* IF=0. The syscall result is already saved. Pass the live frame and
     * window in registers, R9=2 on yield, then both slices on the stack. */
    mov %rsp, %rsi
    mov $22, %edx
    mov $0x200000, %ecx
    mov $0x15800000, %r8d
    pushq $(19*36864+289*512)
    pushq $proc_store
    pushq page_count(%rip)
    pushq $page_state
    call avis_deadline
    add $32, %rsp
    movb $0, goose_active(%rip)
2:  test %eax, %eax
    jz app_resume
.Ldone:
    xor %edi, %edi
    call timer_gate
    movb $0, app_running(%rip)
    mov $0xc0000080, %ecx
    rdmsr
    and $-2, %eax
    wrmsr
    mov host_fs(%rip), %rdi
    call app_set_fs
    fxrstor64 host_fp(%rip)
    lea host_fp(%rip), %rdi
    mov $128, %ecx               /* host_fp and app_fp are adjacent */
    xor %eax, %eax
    rep stosq
    mov app_cr4(%rip), %rax
    mov %rax, %cr4
    mov app_cr0(%rip), %rax
    mov %rax, %cr0
    mov app_host(%rip), %rsp
    mov tss+4(%rip), %rdi
    sub $8192, %rdi
    mov $1024, %ecx
    xor %eax, %eax
    rep stosq
    mov %rax, tss+4(%rip)
    mov %rax, app_rsp(%rip)
    mov %rax, app_root(%rip)
    .irp reg,r15,r14,r13,r12,rbp,rbx
        pop %\reg
    .endr
    ret
.size app_trap,.-app_trap
.section .note.GNU-stack,"",@progbits

.text
/* SysV leaves. Return one unmodified scan code or COM1 byte + 256.
 * The caller runs inside a syscall with IF set and no runnable peer.
 * Subtract only halted PIT intervals from the application CPU budget.
 * Do not reset the elapsed counter or suppress the pending IRQ. */
.globl tty_input
.type tty_input,@function
tty_input:
    /* RDI: absolute PIT deadline, zero for the ordinary blocking read. */
    test %rdi,%rdi
    jz .Lpoll_input
    cmp %rdi,irq_ticks(%rip)
    jb .Lpoll_input
    mov $-2,%rax
    ret
.Lpoll_input:
    mov $0x3fd,%dx
    in %dx,%al
    cmp $255,%al
    je .Lkeyboard
    test $1,%al
    jz .Lkeyboard
    mov %al,%cl
    mov $0x3f8,%dx
    in %dx,%al
    test $0x1e,%cl
    jnz .Ltty_error
    movzbl %al,%eax
    add $256,%eax
    ret
.Lkeyboard:
    in $0x64,%al
    test $1,%al
    jz .Lsleep
    mov %al,%cl
    in $0x60,%al
    test $0x20,%cl               /* ignore auxiliary devices */
    jnz .Lsleep
    test $0xc0,%cl               /* parity/timeout invalidates this line */
    jnz .Ltty_error
    movzbl %al,%eax
    ret
.Ltty_error:
    mov $-1,%rax
    ret
.Lsleep:
    cli
    mov irq_ticks(%rip),%rcx
    sti
    hlt
    sub irq_ticks(%rip),%rcx
    sub %rcx,app_base_ticks(%rip)
    jmp tty_input
.size tty_input,.-tty_input

.globl pit_count
.type pit_count,@function
pit_count:
    mov irq_ticks(%rip),%rax
    ret
.size pit_count,.-pit_count

/* Called with goose_active set and no ready peer. Preserve the caller's
 * IF. A tick arriving between testing the deadline and HLT must wake us.
 * Only subtract intervals actually spent halted from the CPU counter. */
.globl disk_new_job
.type disk_new_job,@function
disk_new_job:
    movq $400,disk_ticks_left(%rip)
    ret
.size disk_new_job,.-disk_new_job

.globl pit_idle_until
.type pit_idle_until,@function
pit_idle_until:
    pushfq
    cli
    mov irq_ticks(%rip),%rcx
    cmp %rdi,%rcx
    jae .Lwait_done
    mov %rcx,%rax
.Lwait_next:
    sti
    hlt
    cli
    mov irq_ticks(%rip),%rdx
    cmp %rdi,%rdx
    jb .Lwait_next
    sub %rax,%rdx
    add %rdx,app_base_ticks(%rip)
.Lwait_done:
    popfq
    ret
.size pit_idle_until,.-pit_idle_until

/* Explicit stores for the two private 16-byte sampling buffers. */
.globl clear_sample,clear_pair
.type clear_sample,@function
.type clear_pair,@function
clear_sample:
clear_pair:
    movq $0,(%rdi)
    movq $0,8(%rdi)
    ret
.size clear_sample,.-clear_sample
.size clear_pair,.-clear_pair

/* Copy the self-contained Win64 ABI bridge into a new RX user page.
 * RDI=staging alias, leaf, only caller-saved registers changed. */
.globl win_copy
.type win_copy,@function
win_copy:
    lea .Lwin(%rip),%rsi
    mov $(.Lwin_end-.Lwin),%ecx
    rep movsb
    ret
.size win_copy,.-win_copy
.section .rodata
.Lwin:
    sub $32,%rsp
    call *.Lwin_entry(%rip)
    mov %eax,%ecx
    jmp .Lwin_exit
    .org .Lwin+32
.Lwin_exit:
    mov %ecx,%edi
    mov $60,%eax
    syscall
    ud2
    .org .Lwin+64
    mov $1,%eax
    cmp $-11,%ecx
    je 1f
    inc %eax
    cmp $-12,%ecx
    je 1f
    mov $-1,%rax
1:  ret
    .org .Lwin+96
    xor %eax,%eax
    cmpq $0,40(%rsp)
    jne 1f
    push %rdi
    push %rsi
    mov %rcx,%rdi
    mov %rdx,%rsi
    mov %r8d,%edx
    mov %r9,%r10
    mov $0x4159,%eax
    syscall
    pop %rsi
    pop %rdi
1:  ret
    .org .Lwin+160
.Lwin_entry: .quad 0
.Lwin_end:
