/* AVFS containing an interpreter, three memory boundary probes and echo. */
.section .rodata
.ascii "AVFS"
.long 1,(index_end-index_start)/80
index_start:
.macro node parent,kind,label,amount
    .long \parent,\kind,2f-1f,\amount
1:  .ascii "\label"
2:  .zero 64-(2b-1b)
.endm
node 0,2,lib64,0
node 0,2,usr,0
node 2,2,lib,0
node 1,5,ld-linux-x86-64.so.2,endld-ld
node 3,1,libc.so.6,endc-libc
.irp n,p255,p256,p257,echo
    node 0,5,\n,end_\n-start_\n
.endr
index_end:
ld: .incbin "/lib64/ld-linux-x86-64.so.2"
endld:
libc: .incbin "/usr/lib/libc.so.6"
endc:
.irp n,p255,p256,p257
start_\n\():
    .incbin "build/\n"
end_\n\():
.endr
start_echo: .incbin "/usr/bin/echo"
end_echo:
.section .note.GNU-stack,"",@progbits
