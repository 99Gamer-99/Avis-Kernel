/* No libc startup, so there is no inherited registration. x86-64 Linux ABI. */
.bss
.balign 64
area: .skip 64
.text
.globl _start
.macro probe step,ptr,len,flags,expected
    mov $\step,%ebx
    mov $334,%eax
    mov $\ptr,%edi
    mov $\len,%esi
    mov $\flags,%edx
    mov $0x53053053,%r10d
    syscall
    cmp $\expected,%rax
    jne finish
.endm
_start:
    movq $-1,area
    probe 1,area,32,0,0
    cmpl $0,area+4
    jl finish
    probe 2,area,32,0,-16
    probe 3,area,32,1,0
    cmpl $-1,area+4
    jne finish
    probe 4,area,31,0,-22
    probe 5,area+1,32,0,-22
    probe 6,area,32,0,0
    probe 7,area,32,1,0
    xor %ebx,%ebx
finish:
    mov %ebx,%edi
    mov $60,%eax
    syscall
    ud2
