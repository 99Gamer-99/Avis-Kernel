/* Private QEMU system-image variant only. Keep the ordinary ATA driver
 * unchanged. It is the only code allowed to address physical LBAs. */
#define ata_identify physical_identify
#define ata_io physical_io
#include "ata.S"
#undef ata_identify
#undef ata_io
.local physical_identify
.local physical_io

.bss
system_ready: .byte 0
.text
.globl ata_identify
.type ata_identify,@function
ata_identify:
    movb $0,system_ready(%rip)
    push %rdi
    call physical_identify
    cmp $32768,%rax
    jne .Lbad_disk
    mov (%rsp),%rdi
    xor %esi,%esi
    mov $1,%edx
    mov $1,%ecx
    call physical_io
    test %rax,%rax
    jne .Lbad_disk
    mov (%rsp),%rdi
    /* "AVISHD01", first data sector 2048, 30720 logical sectors. */
    movabs $0x3130444853495641,%rax
    cmp %rax,(%rdi)
    jne .Lbad_disk
    cmpl $2048,8(%rdi)
    jne .Lbad_disk
    cmpl $30720,12(%rdi)
    jne .Lbad_disk
    pop %rdi
    movb $1,system_ready(%rip)
    mov $30720,%eax
    ret
.Lbad_disk:
    pop %rdi
.Lrange:
    mov $-5,%rax
    ret
.size ata_identify,.-ata_identify

.globl ata_io
.type ata_io,@function
ata_io:
    /* Reject before addition, including high bits. physical_io performs
     * the independent full-request end check against the device size. */
    cmpb $1,system_ready(%rip)
    jne .Lrange
    cmp $30720,%rdx
    jae .Lrange
    add $2048,%rdx
    jmp physical_io
.size ata_io,.-ata_io
