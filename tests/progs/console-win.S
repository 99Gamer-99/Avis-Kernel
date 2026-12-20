/* x64 Windows console program. Win64 calling convention, no Avis ABI. */
.text
.globl mainCRTStartup
mainCRTStartup:
    sub $40,%rsp
    /* Verify failure and no partial output for unsupported requests. */
.macro refused handle,overlap,target,length
    mov $\handle,%rcx
    lea bad(%rip),%rdx
    mov $\length,%r8d
    lea \target(%rip),%r9
    movq $\overlap,32(%rsp)
    call *__imp_WriteFile(%rip)
    mov $98,%ecx
    test %eax,%eax
    jnz done
    cmpl $0,written(%rip)
    jne done
.endm
    refused -1,0,written,3
    refused 1,1,written,3
    refused 1,0,bad,3
    refused 1,0,written,65537
    mov $-11,%ecx
    call *__imp_GetStdHandle(%rip)
    mov %rax,%rcx
    lea message(%rip),%rdx
    mov $(endmsg-message),%r8d
    lea written(%rip),%r9
    movq $0,32(%rsp)
    call *__imp_WriteFile(%rip)
    mov $99,%ecx
    test %eax,%eax
    jz done
    cmpl $(endmsg-message),written(%rip)
    jne done
    mov $42,%ecx
done:
    call *__imp_ExitProcess(%rip)
    ud2
.section .rdata,"dr"
message: .ascii "Merhaba PE32+\n"
endmsg:
bad: .ascii "BAD!"
.data
written: .long 0
