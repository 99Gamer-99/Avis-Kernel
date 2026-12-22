/* Check actual user-mode execution, not CPUID's advertised core count.
 * QEMU pc-i440fx with one socket, one or two cores and no SMT. */
.bss
.balign 4096
stack: .skip 16384
top:
tls: .skip 64
ptid: .skip 4
ctid: .skip 4
counter: .skip 4
ids: .skip 2
.text
.globl _start
_start:
    movl $-1,ctid
    mov $56,%eax
    mov $0x1390f00,%edi
    mov $top,%esi
    mov $ptid,%edx
    mov $ctid,%r10d
    mov $tls,%r8d
    syscall
    test %rax,%rax
    js fail
    setz %r12b
    movzbl %r12b,%r12d
    mov $524288,%r13d
    mov $0x41564953,%r14d
1:  lock incl counter
    dec %r13d
    jnz 1b
    xor %r14d,%r14d
    mov $1,%eax
    cpuid
    shr $24,%ebx
    add $48,%bl
    mov %bl,ids(%r12)
    test %r12d,%r12d
    jnz exit
    mov $10000,%r13d
2:  cmpl $0,ctid
    je joined
    mov $24,%eax
    syscall
    dec %r13d
    jnz 2b
fail:
    mov $1,%edi
    mov $231,%eax
    syscall
    ud2
joined:
    cmpl $1048576,counter
    jne fail
    mov $1,%eax
    mov $1,%edi
    mov $ids,%esi
    mov $2,%edx
    syscall
    cmp $2,%rax
    jne fail
exit:
    xor %edi,%edi
    mov $60,%eax
    syscall
    ud2
