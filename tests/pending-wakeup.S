/* Isolated check. Latch one real IRQ0 while returning from the second
 * deferred timer IRQ. Fail closed if the PIC never reports a pending edge.
 * RAX and RCX are already saved. No software interrupts or host sleeps. */
    cmpq $6, irq_ticks(%rip)
    jne .Lend_pending_probe
    mov $0x0a, %al
    out %al, $0x20
    mov $2000000, %ecx
.Lwait_pending_probe:
    in $0x20, %al
    test $1, %al
    jnz .Lend_pending_probe
    loop .Lwait_pending_probe
    mov $0xe204, %edi
    call stop_boot
.Lend_pending_probe:
