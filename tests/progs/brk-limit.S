/* Place this page immediately below LOAD_END. The very first byte of
 * growth would cross the absolute limit, well inside the per-image quota. */
.bss
.balign 4096
.skip 4096
limit:
.text
/* Ring 3 ELF entry. No arguments, RSP%16=0. Clobbers caller state.
 * Query the break before and after the rejected request. Exit never returns. */
.globl _start
_start:
    xor %edi, %edi
    mov $12, %eax
    syscall
    cmp $limit, %rax
    jne fail
    mov $limit+1, %edi
    mov $12, %eax
    syscall
    cmp $limit, %rax
    jne fail
    xor %edi, %edi
    mov $12, %eax
    syscall
    cmp $limit, %rax
    jne fail
    xor %edi, %edi
    jmp done
fail:
    mov $1, %edi
done:
    mov $60, %eax
    syscall
    ud2
.section .note.GNU-stack,"",@progbits
