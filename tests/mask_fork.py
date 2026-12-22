"""Signal mask inheritance and separation, with exact mutation diagnoses."""
from pathlib import Path
import signal
import subprocess
import sys

import apps
import guest
import variants

PROGRAM = Path('build/mask-fork')
PROCESS = 'src/process.goose'
CASES = [
    ('mask-immutable', PROCESS, 'elf64(data,0) & ~0x40100', 'elf64(data,0)', 'mask 2'),
    ('mask-operation', PROCESS, 'set != 0 && how > 2', 'set != 0 && how > 3', 'mask 3'),
    ('mask-inherit', PROCESS, 'put64(s,72,blocked_bits);', 'put64(s,72,0);', 'mask 7'),
]


def probe(qemu, kernel):
    out = guest.run(qemu, kernel, [PROGRAM, PROGRAM], 'avis-run', shift=1)
    for code in range(11):
        if out == 2 * apps.success(PROGRAM, b'', 'EXIT ' + str(code)):
            return 'mask ' + str(code) if code else 'OK'
    raise apps.Mismatch(repr(out))


if __name__ == '__main__':
    signal.signal(signal.SIGALRM, apps.timeout)
    if sys.argv[1] == 'probe':
        result = probe(*sys.argv[2:4])
        print(result)
        sys.exit(int(result != 'OK'))
    goose, qemu = sys.argv[1:]
    ref = subprocess.run([PROGRAM], capture_output=True, timeout=5)
    apps.require((ref.returncode, ref.stdout, ref.stderr) == (0, b'', b''), repr(ref))
    apps.require(probe(qemu, 'avis-kernel') == 'OK', 'mask-fork')
    print('mask-fork | Linux = Avis x2 | SIGKILL, SIGSTOP, fork, private masks, EFAULT, EINVAL')
    variants.run(goose, qemu, __file__, CASES)
