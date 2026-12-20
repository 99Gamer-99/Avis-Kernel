/* Test fragment replacing the ready branch of wait_for, in a private
 * copy only. Wait for the last sector of the AD01 write (LBA 0), then
 * hold the response for 500,000 polls. Keep actual BSY, ERR, DF and DRQ
 * checks, PIT reads and the loop budget in the driver. R10 holds the LBA
 * and is dead after the command. IDENTIFY uses a pointer in R8. */
    jne .Lmore\@
    cmp $1,%r8
    jne .Lready\@
    test %r9,%r9
    jnz .Lready\@
    cmp $500000,%r10d
    jae .Lready\@
    inc %r10d
    jmp .Lmore\@
