"""Check real thread-local state and that three specific regressions are seen."""
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory

import apps
import dynamic
import guest
import variants

CASES = [
    ('ap-offline', 'arch/x86_64/duo.S', 'cmp $2,%ebx\n    jb .Lsingle',
     'cmp $3,%ebx\n    jb .Lsingle', 'CPU 00'),
    ('rseq-abort', 'src/syscall.goose', 'return abort;', 'return pc;', 'step 72'),
    ('sigreturn-fp', 'src/syscall.goose', 'proc_select(p[pos+192],physical(0));',
     '', 'step 81'),
]


def probe(qemu, kernel, label):
    if label == 'ap-offline':
        prog = Path('build/cpu-work')
        out = guest.run(qemu, kernel, [prog, prog], 'avis-run', cpus=2, shift=None)
        if out == 2 * apps.success(prog, b'00'):
            return 'CPU 00'
        apps.require(out == 2 * apps.success(prog, b'01'), repr(out))
    else:
        prog = Path('build/linux-startup')
        out = guest.run(qemu, kernel, [prog, prog], 'avis-run user 1234 5678', shift=1)
        if out != 2 * apps.success(prog, b'P'):
            codes = re.findall(rb'APP BEGIN\n\nAPP EXIT (\d+) REAP [1-9][0-9]* OK\n', out)
            apps.require(len(codes) == 2 and codes[0] == codes[1], repr(out))
            return 'step ' + codes[0].decode()
    return 'OK'


def signals(qemu, kernel):
    with TemporaryDirectory(dir='build') as tmp:
        exe = Path(tmp) / 'multi-signal'
        subprocess.run(['gcc', '-O1', '-Wall', '-Wextra', '-Werror', '-fPIE', '-pie',
                        '-pthread', 'tests/progs/multi-signal.c', '-o', exe], check=True)
        host = subprocess.run([exe], capture_output=True, timeout=6)
        apps.require((host.returncode, host.stdout, host.stderr) == (0, b'OK', b''), repr(host))
        fs = dynamic.volume(Path(tmp) / 'lib.avfs', 'ok')
        for cpus in (1, 2):
            out = guest.run(qemu, kernel, [fs, exe, exe], 'avis-run fs test', cpus=cpus, shift=None)
            apps.require(re.fullmatch(rb'(APP BEGIN\nOK\nAPP EXIT 0 REAP [1-9][0-9]* OK\n){2}', out),
                         repr(out))
            print(cpus, 'vCPU: Linux = Avis x2, 5 threads, 50 signals, rseq and affinity OK', flush=True)


if __name__ == '__main__':
    if sys.argv[1] == 'probe':
        result = probe(*sys.argv[2:])
        print(result)
        sys.exit(int(result != 'OK'))
    signals(sys.argv[1], sys.argv[2])
    variants.run(sys.argv[3], sys.argv[1], __file__, CASES)
