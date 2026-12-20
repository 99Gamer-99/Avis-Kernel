/* Assemble as a position-independent executable with PAGES=255/256/257. */
.file "bss.S"
.section .bss
.balign 4096
block: .skip PAGES*4096
end:
.section .text
.globl _start
_start:
    lea block(%rip),%rdi
    mov $(PAGES*512),%ecx
    xor %eax,%eax
    repe scasq
    jne failed
    movb $67,block(%rip)
    movb $71,end-1(%rip)
    cmpb $67,block(%rip)
    jne failed
    cmpb $71,end-1(%rip)
    jne failed
    xor %edi,%edi
    jmp done
failed:
    mov $99,%edi
done:
    mov $60,%eax
    syscall
    ud2
.section .note.GNU-stack,"",@progbits
