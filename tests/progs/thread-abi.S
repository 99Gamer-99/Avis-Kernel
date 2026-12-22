/* Avis two-lane profile. Never execute these negative guest-only cases
 * natively. Every pair must rendezvous twice and release its slot. */
.section .rodata
ro: .quad 0,0
.bss
.balign 4096
space: .skip 8192
top:
tls: .skip 64
ptid: .skip 4
ctid: .skip 4
word: .skip 4
rounds: .skip 4
finished: .skip 4
.text
.globl _start
.macro expect_call id,n,a,b,c,d,e,f,want
    mov $\id,%ebx
    mov $\n,%eax
    mov $\a,%rdi
    mov $\b,%rsi
    mov $\c,%rdx
    mov $\d,%r10
    mov $\e,%r8
    mov $\f,%r9
    syscall
    cmp $\want,%rax
    jne fail
.endm
_start:
    movl $-1,ptid
    movl $-1,ctid
    expect_call 1,56,0x10f00,top-1,0,0,0,0,-22
    expect_call 2,56,0x10f00,16,0,0,0,0,-14
    expect_call 3,56,0x1390f00,top,ptid,ro,tls,0,-14
    expect_call 4,56,0x1390f00,top,ro,ctid,tls,0,-14
    expect_call 5,56,0x1390f00,top,ptid,ctid,ro,0,-14
    expect_call 6,56,0x1390f00,top,ptid,ctid,top-16,0,-22
    expect_call 7,56,0x1390f00,top,ptid+1,ctid,tls,0,-22
    expect_call 8,56,0x1390f00,top,ptid,top-4,tls,0,-22
    expect_call 9,56,0x1390f11,top,ptid,ctid,tls,0,-22
    cmpq $-1,ptid
    jne fail
    expect_call 10,202,word,0,1,0,0,0,-11
    expect_call 11,202,word,0,0,0,0,0,-35
    expect_call 12,202,word+1,1,1,0,0,0,-22
    expect_call 13,202,0,1,1,0,0,0,-14
    expect_call 14,202,word,9,0,0,0,0,-22
    expect_call 15,202,word,0,0,ro,0,0,-110
    expect_call 16,202,word,3,0,0,0,0,-38
    expect_call 17,202,word,1,1,0,0,0,0
    expect_call 18,9,0,4096,5,0x20022,-1,0,-22
    mov $19,%ebx
    mov $9,%eax
    xor %edi,%edi
    mov $4096,%esi
    mov $3,%edx
    mov $0x20022,%r10d
    mov $-1,%r8
    xor %r9d,%r9d
    syscall
    test %rax,%rax
    jle fail
    mov %rax,%r12
    movq $42,4088(%r12)
    movl $32,rounds
pair:
    movl $-1,ctid
    movl $0,finished
    mov $20,%ebx
    mov $56,%eax
    mov $0x1390f00,%edi
    mov $top,%esi
    mov $ptid,%edx
    mov $ctid,%r10d
    mov $tls,%r8d
    syscall
    test %rax,%rax
    jz child
    js fail
    cmp %eax,ptid
    jne fail
    expect_call 21,56,0x10f00,top,0,0,0,0,-11
    # An active stack must stay mapped. Fork is tested with its own child.
    expect_call 22,10,space,8192,1,0,0,0,-16
    expect_call 23,202,word,128,0,0,0,0,0
    expect_call 24,202,word,137,0,0,0,1,0
    mov $25,%ebx
    mov $128,%r14d
join:
    cmpl $0,ctid
    je done
    mov $24,%eax
    syscall
    dec %r14d
    jne join
    jmp fail
done:
    cmpl $1,finished
    jne fail
    decl rounds
    jne pair
    mov $26,%ebx
    cmpq $42,4088(%r12)
    jne fail
    mov %r12,%rdi
    mov $4096,%esi
    mov $11,%eax
    syscall
    test %rax,%rax
    jne fail
    xor %ebx,%ebx
fail:
    mov %ebx,%edi
    mov $231,%eax
    syscall
    ud2
child:
    mov $27,%ebx
    mov $129,%esi
    call wake
    expect_call 28,202,word,138,1,0,0,2,0
    mov $138,%esi
    call wake
    movl $1,finished
    xor %edi,%edi
    mov $60,%eax
    syscall
    ud2
wake:
    mov $128,%r15d
again:
    mov $202,%eax
    mov $word,%edi
    mov $1,%edx
    xor %r10d,%r10d
    xor %r8d,%r8d
    mov $1,%r9d
    syscall
    cmp $1,%rax
    je awake
    test %rax,%rax
    jne fail
    mov $24,%eax
    syscall
    dec %r15d
    jne again
    jmp fail
awake:
    ret
