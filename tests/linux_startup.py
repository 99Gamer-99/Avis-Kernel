"""Check the diagnostic (non-TTY) Linux ABI twice, including teardown."""
from pathlib import Path
import sys

import apps
import guest


def verify(qemu, kernel):
    program = Path('build/linux-startup')
    output = guest.run(qemu, kernel, [program, program], 'avis-run user 1234 5678', shift=1)
    expected = 2 * apps.success(program, b'P')
    apps.require(output == expected, f'linux-startup: {output!r}, expected {expected!r}')


if __name__ == '__main__':
    verify(*sys.argv[1:])
    print('linux-startup x2 | rseq register/restart/unregister, getcpu, siginfo/return, ioctl, tid, action, mask, kill, tgkill, pending, wait SIGTERM')
