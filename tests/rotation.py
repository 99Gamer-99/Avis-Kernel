"""Interleaving must come from PIT ticks, not just wait/exit handoffs."""
from collections import Counter
import signal
import subprocess as sp
import sys

import apps
from apps import require
import guest
import variants


PROG='build/rotation'
CASES=[
    ('pit-turn','src/syscall.goose',
     'if who != trap_owner',
     'if frame[15] == 32 || frame[15] == 256 || who != trap_owner','gap 10'),
    ('child-tid','src/process.goose','if !proc_word(buf,clear_tid,id+1)',
     'if !proc_word(buf,clear_tid,id+2)','incorrect tid'),
]


# Hold two hardware ticks inside write(1). Both run with goose_active set.
# Suppressing just the deferred turn must then let one child finish first.
TICKS=('arch/x86_64/application.S','    jne 1f\n    sti\n1:  /* Last',
       '    jne 1f\n    cmpq $1, 112(%rsp)\n    jne 9f\n    call hold_ticks\n9:  sti\n1:  /* Last')
DEFERRED=('deferred-turn','src/syscall.goose','if who != trap_owner',
          'if frame[15] == 256 || who != trap_owner','gap 10')


def gap(out):
    require(out.endswith(b' done\n') and Counter(out[:-6])==Counter(b'ABC'*10),repr(out))
    return max(abs(out[:i].count(a)-out[:i].count(b))
               for i in range(31) for a in b'ABC' for b in b'ABC')


def rounds(qemu,kernel,shift,watch):
    out=guest.run(qemu,kernel,[PROG]*2,'avis-run',shift=shift,fd=1 if watch else None)
    parts=out.split(b'APP BEGIN\n')
    require(len(parts)==3 and not parts[0],repr(out))
    if all(b'APP EXIT 3 REAP 25 OK\n' in p for p in parts[1:]):
        return 'incorrect tid'
    for part in parts[1:]:
        body,sep,tail=part.partition(b'\nAPP EXIT 0 REAP ')
        require(sep and tail==b'25 OK\n',repr(part))
        diff=gap(body)
        if watch:
            print('PIT shift',shift,body,'max gap',diff,flush=True)
        if diff>4:
            return 'gap '+str(diff)
    return 'OK'


if __name__=='__main__':
    signal.signal(signal.SIGALRM,apps.timeout)
    if sys.argv[1]=='probe':
        result=rounds(sys.argv[2],sys.argv[3],3 if sys.argv[4]==DEFERRED[0] else 5,False)
        print(result)
        sys.exit(int(result!='OK'))
    goose,qemu=sys.argv[1:]
    for _ in range(2):
        lin=sp.run([PROG],capture_output=True,timeout=5)
        require(lin.returncode==0 and not lin.stderr,'Linux rotation')
        print('Linux rotation',lin.stdout,'max gap',gap(lin.stdout))
    for shift in (5,4,3):
        verdict=rounds(qemu,'avis-kernel',shift,True)
        require(verdict=='OK',f'PIT shift={shift}: {verdict}, limit 4')
    variants.run(goose,qemu,__file__,CASES)
    variants.run(goose,qemu,__file__,[DEFERRED],fixture=TICKS)
