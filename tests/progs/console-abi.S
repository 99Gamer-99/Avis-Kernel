/* Every comparison returns its case number on failure. */
.section .rodata
root: .asciz "/"
path: .asciz "/tmp/file"
tree: .asciz "/tmp/tree"
subdir: .asciz "/tmp/tree/sub"
alias: .asciz "/tmp/alias"
through_alias: .asciz "/tmp/alias/new"
relative: .asciz "new"
outside: .asciz "/tmp/tree/../moved"
moved: .asciz "/tmp/moved/sub"
.bss
.balign 8
buf: .skip 512
.text
.globl _start
.macro expect step,n,a,b,c,r,d=0
    mov $\step,%ebx
    mov $\n,%eax
    mov $\a,%rdi
    mov $\b,%rsi
    mov $\c,%rdx
    mov $\d,%r10d
    syscall
    cmp $\r,%rax
    jne finish
.endm
_start:
    expect 84,0x415c,1,buf,1,-22
    expect 85,0x415c,0,0,1,-14
    expect 86,0x415c,0,buf,0,0
    expect 87,0x415c,0,buf,1,-22,1
    expect 88,0x415d,1,0,1,-14
    expect 89,0x415d,1,buf,1,-22
    expect 90,0x415d,2,buf,1,-22
    expect 91,0x415d,2,buf,354,-22
    expect 92,0x415d,1,root,1,-22,2
    expect 93,115,0,0,0,0
    expect 94,115,-1,buf,0,-22
    expect 95,115,1,buf,0,0
    expect 96,72,1,3,0,1
    expect 97,72,1,2,0,-95
    expect 71,16,1,0x5413,buf,0
    cmpl $0x00500019,buf
    jne finish
    expect 72,16,0,0x5401,buf,0
    cmpb $0x1a,buf+12
    jne finish
    expect 73,16,1,0x5402,buf,-25
    expect 74,16,2,0x5413,0,-14
    expect 75,262,1,root+1,buf,0,0x1000
    cmpw $0x2190,buf+24
    jne finish
    expect 76,262,2,0,buf,-14,0x1000
    expect 77,262,0,root+1,0,-14,0x1000
    expect 78,262,1,relative,buf,-20,0x1000
    expect 43,0x415a,16,0,0,0
    expect 44,0x415a,0,0,0,-2
    expect 45,0x415a,16,1,0,-22
    expect 46,0x415a,17,0,0,-22
    expect 1,63,0,0,0,-14
    expect 2,63,buf,0,0,0
    cmpl $0x73697641,buf
    jne finish
    expect 3,79,buf,1,0,-34
    expect 4,79,root,2,0,-14
    expect 5,79,buf,2,0,2
    cmpw $47,buf
    jne finish
    expect 6,228,2,buf,0,-22
    expect 98,228,0,buf,0,0
    cmpq $946684800,buf
    jb finish
    expect 7,228,1,0,0,-14
    expect 8,228,1,buf,0,0
    cmpq $1000000000,buf+8
    jae finish
    expect 9,24,0,0,0,0
    expect 10,0x4158,0,0,0,3
    expect 11,0x4158,2,0,0,-22
    expect 12,0x4158,1,32,0,-22
    expect 13,0x4158,1,31,0,-1
    expect 14,41,2,1,0,-1
    expect 15,57,0,0,0,-1
    expect 16,59,0,0,0,-1
    expect 17,217,3,buf,24,-9
    expect 18,257,-100,root,65536,3
    expect 19,217,3,buf,23,-22
    expect 20,217,3,root,24,-14
    expect 21,217,3,buf,24,24
    cmpq $1,buf+8
    jne finish
    cmpw $46,buf+19
    jne finish
    expect 22,217,3,buf,24,24
    cmpw $0x2e2e,buf+19
    jne finish
    expect 23,217,3,buf,24,24
    cmpl $0x00706d74,buf+19
    jne finish
    expect 24,217,3,buf,24,0
    expect 25,0x4157,3,0,0,0
    expect 26,217,3,buf,24,-13
    expect 27,3,3,0,0,0
    /* Reject two spelling-independent paths back into the source.
     * A path which walks out via ".." is a legal destination. */
    expect 54,258,-100,tree,0700,0
    expect 55,258,-100,subdir,0700,0
    expect 56,266,subdir,-100,alias,0
    expect 57,264,-100,tree,-100,-22,through_alias
    expect 58,257,-100,subdir,65536,3
    expect 59,264,-100,tree,3,-22,relative
    expect 60,3,3,0,0,0
    expect 61,264,-100,tree,-100,0,outside
    expect 62,257,-100,moved,65536,3
    expect 63,3,3,0,0,0
    expect 28,257,-100,path,193,3
    expect 29,217,3,buf,24,-20
    expect 30,1,3,root,1,1
    expect 31,0x4158,1,1,0,0
    expect 32,1,3,root,1,-1
    expect 33,77,3,0,0,-1
    expect 34,257,-100,path,1,-1
    expect 35,263,-100,path,0,-1
    expect 36,3,3,0,0,0
    expect 37,0x4158,1,3,0,-1
    expect 47,0x415a,16,0,0,10
    .rept 16
    expect 48,57,0,0,0,-1
    .endr
    expect 49,0x415a,16,0,0,26
    expect 50,0x415a,15,0,0,0x1003901
    expect 51,0x415a,0,0,0,0x1003901
    expect 38,0x4158,1,0,0,0
    expect 52,0x415a,16,0,0,-1
    expect 53,0x415b,path,0,0,-1
    expect 68,0x415c,0,buf,1,-1
    expect 69,0x415d,1,root,1,-1
    expect 39,0,0,buf,1,-1
    expect 40,3,1,0,0,0
    expect 41,3,1,0,0,-9
    expect 70,72,1,3,0,-9
    expect 79,16,1,0x5413,buf,-9
    expect 80,262,1,root+1,buf,-9,0x1000
    expect 42,1,1,buf,1,-9
    xor %ebx,%ebx
finish:
    mov %ebx,%edi
    mov $60,%eax
    syscall
    ud2
.section .note.GNU-stack,"",@progbits
