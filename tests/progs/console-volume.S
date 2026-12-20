/* Local AVFS built from the dynamic-probe runtime. No host files on CD. */
.section .rodata
.ascii "AVFS"
.long 1,(index_end-index)/80
index:
.macro node parent,kind,name,size=0
    .long \parent,\kind,2f-1f,\size
1:  .ascii "\name"
2:  .zero 64-(2b-1b)
.endm
node 0,2,lib64
node 0,2,usr
node 2,2,lib
node 0,3,lib,7
node 1,5,"ld-linux-x86-64.so.2",libc-loader
node 3,1,libc.so.6,hello-libc
node 0,5,hello,echo-hello
node 0,5,echo,uname-echo
node 0,5,uname,pwd-uname
node 0,5,pwd,policy-pwd
node 0,5,policy,printf-policy
node 0,5,printf,basename-printf
node 0,5,basename,dirname-basename
node 0,5,dirname,true-dirname
node 0,5,true,false-true
node 0,5,false,id-false
node 0,5,id,cat-id
node 0,5,cat,spin-cat
node 0,5,spin,hello_txt-spin
node 0,1,ornek.txt,end-hello_txt
#ifdef AVIS_MIXED
node 0,5,merhaba.exe,unknown-end
node 0,5,unknown.exe,finish-unknown
#endif
index_end:
.ascii "usr/lib"
loader: .incbin "/lib64/ld-linux-x86-64.so.2"
libc: .incbin "/usr/lib/libc.so.6"
hello: .incbin "build/hello-static"
echo: .incbin "/usr/bin/echo"
uname: .incbin "/usr/bin/uname"
pwd: .incbin "/usr/bin/pwd"
policy: .incbin "build/console-child"
printf: .incbin "/usr/bin/printf"
basename: .incbin "/usr/bin/basename"
dirname: .incbin "/usr/bin/dirname"
true: .incbin "/usr/bin/true"
false: .incbin "/usr/bin/false"
id: .incbin "/usr/bin/id"
cat: .incbin "/usr/bin/cat"
spin: .incbin "build/SPIN"
hello_txt: .ascii "Avis ilk dosya\n"
end:
#ifdef AVIS_MIXED
    .incbin "build/merhaba.exe"
unknown: .incbin "build/win-library.exe"
finish:
#endif
.section .note.GNU-stack,"",@progbits
