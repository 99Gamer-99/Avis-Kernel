.set COM1, 0x3f8
.text

/* SysV: no arguments or result. Preserve RBX, RBP, R12-R15 and RSP.
 * Entry RSP%16=8, leaf. Configure COM1 for polled 115200 8N1, clear FIFOs. */
.globl serial_init
.type serial_init, @function
serial_init:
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
1:  in %dx, %al
    test $0x20, %al
    jz 1b
    mov $COM1, %dx
    mov %dil, %al
    out %al, %dx
    ret
.size serial_write, .-serial_write

/* SysV: RDI = data, RSI = length in bytes (>=0), no result.
 * Preserve RBX, RBP, R12-R15 and RSP. Entry RSP%16=8, 0 before call.
 * Read exactly length bytes and transmit to COM1. Zero length reads nothing. */
.globl serial_write_str
.type serial_write_str, @function
serial_write_str:
    test %rsi, %rsi
    jle 2f
    push %rbx
    push %rbp
    sub $8, %rsp
    mov %rdi, %rbx
    lea (%rdi,%rsi), %rbp
1:  movzbl (%rbx), %edi
    call serial_write
    inc %rbx
    cmp %rbp, %rbx
    jne 1b
    add $8, %rsp
    pop %rbp
    pop %rbx
2:  ret
.size serial_write_str, .-serial_write_str

.section .note.GNU-stack,"",@progbits
