/* AVFS with locally installed runtime loader and C library.
 * The output is temporary input for the VM and stays on this host. */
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
node 0,3,lib,7
node 1,5,ld-linux-x86-64.so.2,endld-ld
node 3,1,libc.so.6,endc-libc
node 0,2,etc,0
node 7,1,passwd,pwend-pw
node 7,1,group,gend-gr
.irp n,wc,cat,head,tail,od,stat,test,sort,readlink,realpath,du,cut,nproc,sleep,whoami,id,echo,uname
    node 0,5,\n,end_\n-start_\n
.endr
index_end:
.ascii "usr/lib"
ld: .incbin "/lib64/ld-linux-x86-64.so.2"
endld:
libc: .incbin "/usr/lib/libc.so.6"
endc:
pw: .ascii "avisqa:x:1000:1000:Avis QA:/:/bin/sh\n"
pwend:
gr: .ascii "avisqa:x:1000:\n"
gend:
.irp n,wc,cat,head,tail,od,stat,test,sort,readlink,realpath,du,cut,nproc,sleep,whoami,id,echo,uname
start_\n\():
    .incbin "/usr/bin/\n"
end_\n\():
.endr
.section .note.GNU-stack,"",@progbits
