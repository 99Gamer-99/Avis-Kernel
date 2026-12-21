/* QEMU i440fx, legacy virtio-net at 00:05.0 only. Both virtqueues have
 * 256 entries. Descriptors 0..4095, avail at 4096 and used at 8192.
 * Physical addresses are the supervisor's identity-mapped BSS. No user
 * page is ever published to the device. SysV leaf entries, RSP%16=8,
 * preserve RBX, RBP, RSP and R12..15. Only one CPU owns the queues. */
.bss
.balign 4096
.globl nic_mem, nic_end
nic_mem:
rxq: .skip 12288
txq: .skip 12288
rxbuf: .skip 16*2048
txbuf: .skip 2048
last_rx: .short 0
ioport: .short 0
old_command: .short 0
.balign 8
nic_end:
.text
/* () -> RAX=0 on success, -ENODEV otherwise. Fixed PCI location, ID and
 * I/O BAR checked before any device programming. IRQs suppressed. */
.globl nic_start
.type nic_start,@function
nic_start:
    mov $0xcf8,%dx
    mov $0x80002800,%eax
    out %eax,%dx
    mov $0xcfc,%dx
    in %dx,%eax
    cmp $0x10001af4,%eax
    jne .Lmissing
    mov $0xcf8,%dx
    mov $0x80002810,%eax
    out %eax,%dx
    mov $0xcfc,%dx
    in %dx,%eax
    test $1,%al
    jz .Lmissing
    and $-4,%eax
    cmp $0x1000,%eax
    jb .Lmissing
    cmp $0xffc0,%eax
    ja .Lmissing
    mov %ax,ioport(%rip)
    mov $0xcf8,%dx
    mov $0x80002804,%eax
    out %eax,%dx
    mov $0xcfc,%dx
    in %dx,%ax
    mov %ax,old_command(%rip)
    or $5,%ax
    out %ax,%dx
    movzwl ioport(%rip),%r8d
    lea 18(%r8),%edx
    xor %eax,%eax
    out %al,%dx
    in %dx,%al
    test %al,%al
    jnz .Lbad_device
    mov $1,%al
    out %al,%dx
    mov $3,%al
    out %al,%dx
    mov %r8d,%edx
    in %dx,%eax
    test $32,%al
    jz .Lbad_device
    lea 4(%r8),%edx
    mov $32,%eax
    out %eax,%dx
    lea 20(%r8),%edx
    in %dx,%eax
    cmp $0x12005452,%eax
    jne .Lbad_device
    add $4,%edx
    in %dx,%ax
    cmp $0x5634,%ax
    jne .Lbad_device
    xor %ecx,%ecx
    mov $rxq,%edi
.Lqueue:
    lea 14(%r8),%edx
    mov %ecx,%eax
    out %ax,%dx
    sub $2,%edx
    in %dx,%ax
    cmp $256,%ax
    jne .Lbad_device
    movw $1,4096(%rdi)
    sub $4,%edx
    mov %edi,%eax
    shr $12,%eax
    out %eax,%dx
    mov $txq,%edi
    inc %ecx
    cmp $2,%ecx
    jne .Lqueue
    mov $rxq,%edi
    mov $rxbuf,%esi
    xor %ecx,%ecx
.Lrx_desc:
    mov %rsi,(%rdi)
    movl $2048,8(%rdi)
    movw $2,12(%rdi)
    mov %cx,rxq+4100(,%rcx,2)
    add $16,%edi
    add $2048,%esi
    inc %ecx
    cmp $16,%ecx
    jne .Lrx_desc
    movq $txbuf,txq(%rip)
    mfence
    movw $16,rxq+4098(%rip)
    lea 18(%r8),%edx
    mov $7,%al
    out %al,%dx
    sub $2,%edx
    xor %eax,%eax
    out %ax,%dx
    ret
.Lmissing:
    mov $-19,%rax
    ret
.Lbad_device:
    mov $-19,%r9
    jmp .Lreset
.size nic_start,.-nic_start

/* () -> RAX=0. Stop DMA before wiping descriptors and packet buffers. */
.globl nic_stop
.type nic_stop,@function
nic_stop:
    xor %r9d,%r9d
.Lreset:
    movzwl ioport(%rip),%edx
    test %edx,%edx
    jz .Ldone
    add $18,%edx
    xor %eax,%eax
    out %al,%dx
    in %dx,%al
    mov $0xcf8,%dx
    mov $0x80002804,%eax
    out %eax,%dx
    mov $0xcfc,%dx
    mov old_command(%rip),%ax
    out %ax,%dx
    mfence
    mov $nic_mem,%edi
    mov $(nic_end-nic_mem)/8,%ecx
    xor %eax,%eax
    rep stosq
.Ldone:
    mov %r9,%rax
    ret
.size nic_stop,.-nic_stop

/* RDI=frame, RSI=length -> RAX=0 or negative errno. One synchronous TX
 * descriptor. A timeout leaves it owned by the device until reset. */
.globl nic_send
.type nic_send,@function
nic_send:
    mov $-5,%rax
    cmp $14,%rsi
    jb .Lsent
    cmp $1514,%rsi
    ja .Lsent
    movzwl ioport(%rip),%edx
    test %edx,%edx
    jz .Lsent
    movzwl txq+4098(%rip),%r8d
    cmp txq+8194(%rip),%r8w
    jne .Lsent
    mov %esi,%ecx
    lea 10(%rsi),%eax
    mov %eax,txq+8(%rip)
    mov %rdi,%rsi
    mov $txbuf+10,%edi
    rep movsb
    mfence
    inc %r8w
    mov %r8w,txq+4098(%rip)
    add $16,%edx
    mov $1,%eax
    out %ax,%dx
    mov $100000,%ecx
.Lwait_tx:
    cmp txq+8194(%rip),%r8w
    je .Ltx_ok
    pause
    dec %ecx
    jnz .Lwait_tx
    mov $-110,%rax
.Lsent:
    ret
.Ltx_ok:
    xor %eax,%eax
    ret
.size nic_send,.-nic_send

/* RDI=1514-byte supervisor destination -> RAX copied length, 0 for
 * empty/dropped, -EIO for corrupt ring. Repost after copying. */
.globl nic_recv
.type nic_recv,@function
nic_recv:
    xor %eax,%eax
    movzwl ioport(%rip),%edx
    test %edx,%edx
    jz .Lreceived
    movzwl last_rx(%rip),%ecx
    cmp rxq+8194(%rip),%cx
    je .Lreceived
    mov $-5,%rax
    lfence
    and $255,%ecx
    mov rxq+8196(,%rcx,8),%r8d
    cmp $16,%r8d
    jae .Lreceived
    mov rxq+8200(,%rcx,8),%ecx
    xor %r9d,%r9d
    sub $10,%ecx
    cmp $1514,%ecx
    ja .Lpost
    mov %r8d,%esi
    shl $11,%esi
    add $rxbuf,%esi
    cmpb $0,1(%rsi)
    jne .Lpost
    add $10,%esi
    mov %ecx,%r9d
    rep movsb
.Lpost:
    incw last_rx(%rip)
    movzwl rxq+4098(%rip),%ecx
    and $255,%ecx
    mov %r8w,rxq+4100(,%rcx,2)
    mfence
    incw rxq+4098(%rip)
    add $16,%edx
    xor %eax,%eax
    out %ax,%dx
    mov %r9,%rax
.Lreceived:
    ret
.size nic_recv,.-nic_recv
.section .note.GNU-stack,"",@progbits

/* () -> RAX monotonic PIT count for bounded polling, no effects. */
.text
.globl nic_ticks
.type nic_ticks,@function
nic_ticks:
    mov irq_ticks(%rip),%rax
    ret
.size nic_ticks,.-nic_ticks

/* Read a QEMU RTC register for the guest wall clock. The caller checks
 * update-in-progress, BCD mode and two matching snapshots. */
.globl rtc_register
.type rtc_register,@function
rtc_register:
    mov %edi,%eax
    and $0x7f,%al
    out %al,$0x70
    in $0x71,%al
    movzbl %al,%eax
    ret
.size rtc_register,.-rtc_register
