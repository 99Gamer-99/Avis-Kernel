"""Exercise the production RNG and inject source failures in private kernels."""
from contextlib import redirect_stderr
from io import StringIO
from pathlib import Path
import re
import signal
import subprocess as sp
import sys
from tempfile import TemporaryDirectory

import apps
import boot
import dynamic
import guest
import libc
import processes
import variants

ARCH = 'arch/x86_64/boot.S'
APP = 'src/application.goose'
PROG = Path('build/entropy')
KERNEL = 'avis-kernel'
REJECT = b'ELF REJECT 51 EAGAIN\n'
READ = '    rdrand %rax'


def inject(word, instruction):
    # Count requests, not retries. 1,2 are the boot guard, 3,4 are
    # AT_RANDOM (or PIE offsets), 5,6 are the next pair in a static image.
    return (ARCH, 'app_seed:\n    mov $11, %ecx\n.Lrandom_try:\n'+READ,
            f'''app_seed:
    .pushsection .bss
.Lword: .long 0
.Lattempt: .long 0
    .popsection
    incl .Lword(%rip)
    mov $11, %ecx
.Lrandom_try:
    cmpl ${word}, .Lword(%rip)
    jne 8f
    {instruction}
    jmp 9f
8:
{READ}
9:''')


def stopped(qemu, kernel, cpu):
    # A feature check failure must reach the exact early stop, never #UD
    # or a timeout. Keep the host's raw register dump out of successful logs.
    output = StringIO()
    try:
        with redirect_stderr(output):
            guest.run(qemu, kernel, [apps.HELLO], 'avis-run', cpu=cpu)
    except apps.Mismatch as error:
        if str(error) == 'kernel stop 0xe402':
            return True
        sys.stderr.write(output.getvalue())
        raise
    return False


def probe(qemu, kernel, name):
    if name == 'rng-carry':
        return 'OK' if stopped(qemu, kernel, boot.CPU) else 'ignored CF'
    if name == 'rng-retry':
        if stopped(qemu, kernel, boot.CPU):
            return 'last retry lost'
        return 'OK'
    if name == 'rng-pie':
        with TemporaryDirectory(dir='build') as tmp:
            volume = dynamic.volume(Path(tmp)/'lib', '')
            out = dynamic.boot(qemu, kernel, [volume, dynamic.MAIN, apps.HELLO])
    elif name == 'rng-exec':
        out = guest.run(qemu, kernel, ['build/entropy.avfs', PROG], 'avis-run fs x')
        return check_exit(out, 'exec errno')
    elif name in ('rng-call', 'rng-first'):
        out = guest.run(qemu, kernel, [PROG], 'avis-run 42')
        return check_exit(out, 'call errno')
    else:
        out = guest.run(qemu, kernel, [apps.HELLO]*2, 'avis-run')
    if out == REJECT + apps.success(apps.HELLO):
        return 'OK'
    if name == 'rng-pie':
        apps.require(re.fullmatch(rb'APP BEGIN\nMerhaba\n\nAPP EXIT 0 REAP \d+ OK\n'
                                  +re.escape(apps.success(apps.HELLO)), out), repr(out))
    else:
        apps.require(out == apps.success(apps.HELLO)*2, repr(out))
    return 'weak launch'


def check_exit(out, diagnosis):
    match = re.fullmatch(rb'APP BEGIN\n\nAPP EXIT ([01]) REAP [1-9]\d* OK\n', out)
    apps.require(match, repr(out))
    return 'OK' if match[1] == b'0' else diagnosis


def test(goose, qemu):
    code = sp.check_output(['objdump', '-d', KERNEL], text=True)
    apps.require(re.search(r'\brdrand\b', code) and not re.search(r'\brdtscp?\b', code),
                 'RNG machine code')
    apps.require(stopped(qemu, KERNEL, boot.CPU.replace('+rdrand','-rdrand')), 'missing generator accepted')
    print('RNG absent: controlled stop 0xe402, no clock fallback', flush=True)
    out = guest.run(qemu, KERNEL, [PROG]*2, 'avis-run')
    apps.require(out == apps.success(PROG, b'')*2, repr(out))
    libc.contract(qemu, KERNEL)
    print('RNG AT_RANDOM, fresh samples, flags, bounds and atomic copy OK', flush=True)
    processes.fixture('entropy', [(5, b'tiny', apps.HELLO.read_bytes())])

    # With CF clear the operand is deliberately nonzero. A mistaken
    # acceptance must be observable independently of the zero-word check.
    unavailable = 'mov $0x123400, %eax; clc'
    for label, fault, change in [
            ('rng-carry', inject(1, unavailable),
             (ARCH, 'jc .Lrandom_valid', 'jmp .Lrandom_valid', 'ignored CF')),
            ('rng-retry', inject(1, 'incl .Lattempt(%rip); cmpl $11, .Lattempt(%rip); je 8f; clc'),
             (ARCH, 'mov $11, %ecx', 'mov $10, %ecx', 'last retry lost')),
            ('rng-launch', inject(4, unavailable),
             (APP, ' || second == 0', '', 'weak launch')),
            ('rng-pie', inject(3, unavailable),
             (APP, 'if !random_pair(offsets)', 'if random_pair(offsets) && false', 'weak launch')),
            ('rng-first', inject(5, unavailable),
             (APP, 'first == 0 || second', 'second', 'call errno')),
            ('rng-call', inject(6, unavailable),
             ('src/syscall.goose', '!random_pair(seeds) { return -11;',
              '!random_pair(seeds) { return 0;', 'call errno')),
            ('rng-exec', inject(6, unavailable),
             ('src/process.goose', 'if reason == 51 || (reason == 0 && !random_pair(seeds)) {\n        restore_task(s,frame);\n        return -11;',
              'if reason == 51 || (reason == 0 && !random_pair(seeds)) {\n        restore_task(s,frame);\n        return -8;', 'exec errno')),
            ('rng-stuck', (ARCH, READ, '    mov $0x123400, %eax; stc'),
             (ARCH, 'je .Lno_random', 'nop', 'ignored repeat')),
    ]:
        variants.run(goose, qemu, __file__, [(label, *change)], fixture=fault)


if __name__ == '__main__':
    signal.signal(signal.SIGALRM, apps.timeout)
    if sys.argv[1] == 'probe':
        qemu, kernel, name = sys.argv[2:]
        if name == 'rng-stuck':
            result = 'OK' if stopped(qemu, kernel, boot.CPU) else 'ignored repeat'
        else:
            result = probe(qemu, kernel, name)
        print(result)
        sys.exit(int(result != 'OK'))
    test(*sys.argv[1:])
