"""Timeout, wakeup, fork, wait and exec in a live thread group."""
from pathlib import Path
import re
import signal
import subprocess
import sys

import apps
import guest
import processes
import slides
import variants

APP = Path('build/thread-time')
CASES = [
    ('expired-bitset', 'src/process.goose', 'if wake_tick[me] == 0 { return -110; }',
     'if wake_tick[me] == 0 { return -11; }', 'step 4'),
    ('thread-timeout', 'src/process.goose', 'frame[14] = (-110) as u64;',
     'frame[14] = (-11) as u64;', 'step 7'),
    ('proc-exe', 'src/syscall.goose', "exe_write(who,length,'/');",
     "exe_write(who,length,'!');", 'step 23'),
]


def probe(qemu, kernel, cpus):
    disk = Path('build/thread-time.avfs')
    output = guest.run(qemu, kernel, [disk, APP, APP], 'avis-run fs test', shift=None, cpus=cpus,
                       relocate=slides.relocated if kernel == slides.IMAGE else None)
    codes = re.findall(rb'APP BEGIN\n\nAPP EXIT (\d+) REAP [1-9][0-9]* OK\n', output)
    apps.require(len(codes) == 2 and codes[0] == codes[1], repr(output))
    return 'OK' if codes[0] == b'0' else 'step ' + codes[0].decode()


if __name__ == '__main__':
    signal.signal(signal.SIGALRM, apps.timeout)
    if sys.argv[1] == 'probe':
        result = probe(sys.argv[2], sys.argv[3], 2)
        print(result)
        sys.exit(int(result != 'OK'))
    subprocess.run(['./thread-time'], cwd='build', check=True, timeout=5)
    processes.fixture(APP.name, [(5, APP.name.encode(), APP.read_bytes())])
    for kernel in (sys.argv[2], slides.IMAGE):
        for count in (1, 2):
            result = probe(sys.argv[1], kernel, count)
            apps.require(result == 'OK', result)
            print(kernel, count, 'vCPU: Linux = Avis x2, futex timeout/wake, sleep, mappings, fork, wait4, exec, readlink OK', flush=True)
    variants.run(sys.argv[3], sys.argv[1], __file__, CASES)
