set pagination off
set confirm off
set startup-with-shell off
set disable-randomization off
starti
catch syscall
commands
silent
printf "TRACE %ld %#lx %#lx %#lx %#lx %#lx %#lx %ld\n",$orig_rax,$rdi,$rsi,$rdx,$r10,$r8,$r9,$rax
if $orig_rax == 267
x/s $rsi
end
continue
end
continue
