.set COM1, 0x3f8
.text

/* SysV: no arguments or result. Preserve RBX, RBP, R12-R15 and RSP.
 * Entry RSP%16=8, leaf. Configure COM1 for polled 115200 8N1, clear FIFOs. */
.globl serial_init
.type serial_init, @function
serial_init:
    /* Firmware selected color text mode. A missing VGA reads as 0xff. */
    mov $0x3cc,%dx
    in %dx,%al
    cmp $0xff,%al
    je .Luart
    test $1,%al
    jz .Luart
    movb $1, vga_active(%rip)
    mov $0xb8000,%edi
    mov $0x0720,%eax
    mov $2000,%ecx
    rep stosw
.Luart:
    mov $COM1+3, %dx
    mov $0x80, %al
    out %al, %dx                 /* divisor latch */
    mov $COM1, %dx
    mov $1, %al
    out %al, %dx
    inc %dx
    xor %eax, %eax
    out %al, %dx
    mov $COM1+3, %dx
    mov $3, %al
    out %al, %dx                 /* 8N1, back to data registers */
    mov $COM1+1, %dx
    xor %eax, %eax
    out %al, %dx                 /* no UART interrupts */
    inc %dx
    mov $7, %al
    out %al, %dx                 /* enable and reset FIFOs */
    mov $COM1+4, %dx
    mov $3, %al
    out %al, %dx                 /* DTR, RTS */
    ret
.size serial_init, .-serial_init

/* SysV: DIL = byte, no result. Preserve RBX, RBP, R12-R15 and RSP.
 * Entry RSP%16=8, leaf. Poll COM1 until THR is empty and send one byte. */
.globl serial_write
.type serial_write, @function
serial_write:
    mov $COM1+5, %dx
    mov $65536,%ecx
1:  in %dx, %al
    test $0x20, %al
    jnz 2f
    loop 1b
    jmp .Ldisplay
2:
    mov $COM1, %dx
    mov %dil, %al
    out %al, %dx
.Ldisplay:
    cmpb $0,vga_active(%rip)
    je .Lreturn
    mov vga_pos(%rip),%ecx
    cmp $10,%dil
    je .Lnewline
    cmp $13,%dil
    je .Lhome
    cmp $8,%dil
    je .Lerase
    movzbl %dil,%eax
    or $0x0700,%eax
    mov %ax,0xb8000(,%rcx,2)
    inc %ecx
    jmp .Lbound
.Lerase:
    test %ecx,%ecx
    jz .Lreturn
    dec %ecx
    movw $0x0720,0xb8000(,%rcx,2)
    jmp .Lcursor
.Lnewline:
    add $80,%ecx
.Lhome:
    mov %ecx,%eax
    xor %edx,%edx
    mov $80,%esi
    div %esi
    sub %edx,%ecx
.Lbound:
    cmp $2000,%ecx
    jb .Lcursor
    mov $0xb80a0,%esi
    mov $0xb8000,%edi
    mov $480,%ecx
    rep movsq
    mov $0x0720,%eax
    mov $80,%ecx
    rep stosw
    mov $1920,%ecx
.Lcursor:
    mov %ecx,vga_pos(%rip)
    mov $0x3d4,%dx
    mov $14,%al
    out %al,%dx
    inc %dx
    mov %ch,%al
    out %al,%dx
    dec %dx
    mov $15,%al
    out %al,%dx
    inc %dx
    mov %cl,%al
    out %al,%dx
.Lreturn:
    ret
.size serial_write, .-serial_write

/* SysV: RDI = data, RSI = length in bytes (>=0), no result.
 * Preserve RBX, RBP, R12-R15 and RSP. Entry RSP%16=8, 0 before call.
 * Read exactly length bytes and transmit to COM1. Zero length or end overflow reads nothing. */
.globl serial_write_str
.type serial_write_str, @function
serial_write_str:
    test %rsi, %rsi
    jle 2f
    push %rbx
    push %rbp
    sub $8, %rsp
    mov %rdi, %rbx
    mov %rdi, %rbp
    add %rsi, %rbp
    jc 3f
1:  movzbl (%rbx), %edi
    call serial_write
    inc %rbx
    cmp %rbp, %rbx
    jne 1b
3:  add $8, %rsp
    pop %rbp
    pop %rbx
2:  ret
.size serial_write_str, .-serial_write_str

/* SysV leaf. No args. Return a set-1 byte or -1 on bounded timeout.
 * Discard auxiliary, parity or timeout data. No PIC or IF changes. */
.globl ps2_next
.type ps2_next,@function
ps2_next:
    mov $20000,%ecx
1:  inb $0x64,%al
    test $1,%al
    jnz 2f
    pause
    loop 1b
    mov $-1,%rax
    ret
2:  mov %al,%dl
    inb $0x60,%al
    test $0xe0,%dl
    jnz 3f
    movzbl %al,%eax
    ret
3:  xor %eax,%eax
    ret
.size ps2_next,.-ps2_next
.bss
.balign 4
vga_pos: .long 0
vga_active: .byte 0
.section .note.GNU-stack,"",@progbits

/* Private TTY sheet. CRTC register 9 controls the scan lines per text cell.
 * Save the active font height before QR display and clear the entire used
 * range before restoring the ordinary 80x25 view. No COM1 mirroring. */
.bss
saved_height: .byte 0
saved_cursor: .byte 0
.text
.globl vga_sheet
.type vga_sheet,@function
vga_sheet:
    cmpb $0,vga_active(%rip)
    je .Lnoscreen
    mov $0x3d4,%dx
    mov $9,%al
    out %al,%dx
    inc %dx
    in %dx,%al
    mov %al,saved_height(%rip)
    and $0xe0,%al
    or %dil,%al
    out %al,%dx
    dec %dx
    mov $10,%al
    out %al,%dx
    inc %dx
    in %dx,%al
    mov %al,saved_cursor(%rip)
    or $32,%al
    out %al,%dx
    mov $0x0720,%eax
    cmp $15,%edi
    je .Lpaint
    mov $0x7020,%eax
.Lpaint:
    mov $0xb8000,%edi
    mov $5360,%ecx
    rep stosw
    xor %eax,%eax
    ret
.Lnoscreen:
    mov $-19,%rax
    ret
.size vga_sheet,.-vga_sheet

.globl vga_mark
.type vga_mark,@function
vga_mark:
    cmp $5360,%rdi
    jae 1f
    mov %si,0xb8000(,%rdi,2)
1:  ret
.size vga_mark,.-vga_mark

.globl vga_hide
.type vga_hide,@function
vga_hide:
    mov $0xb8000,%edi
    mov $5360,%ecx
    mov $0x0720,%eax
    rep stosw
    mov $0x3d4,%dx
    mov $9,%al
    out %al,%dx
    inc %dx
    mov saved_height(%rip),%al
    out %al,%dx
    dec %dx
    mov $10,%al
    out %al,%dx
    inc %dx
    mov saved_cursor(%rip),%al
    out %al,%dx
    movl $0,vga_pos(%rip)
    ret
.size vga_hide,.-vga_hide

/* Fixed terminal controls and validated printable bytes only. */
.globl tty_tx
.type tty_tx,@function
tty_tx:
    mov $COM1+5,%dx
    mov $65536,%ecx
1:  in %dx,%al
    test $32,%al
    jnz 2f
    loop 1b
    ret
2:  mov $COM1,%dx
    mov %dil,%al
    out %al,%dx
    ret
.size tty_tx,.-tty_tx
