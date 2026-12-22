"""N marks a successful rejection, exit 0 also requires the valid thread."""
from pathlib import Path
from tempfile import TemporaryDirectory
import re
import subprocess
import sys
import signal
import dynamic
import variants
import apps
import guest

ABI = Path('build/thread-abi')
CASES = [
    ('clone-stack-align', 'src/process.goose', 'top%16 != 0 { return -22; }',
     'top%16 != 0 { return -14; }', 'thread 1'),
    ('futex-mask', 'src/process.goose', 'addr%4 != 0 || mask == 0',
     'addr%4 != 0 || mask == 2', 'thread 14'),
    ('futex-compare', 'src/process.goose', '!= (value & 0xffffffff) { return -11; }',
     '== (value & 0xffffffff) { return -11; }', 'thread 10'),
]


def check_pthread(qemu, kernel):
    # The guest sees only the small AVFS library image and the two ELF modules.
    with TemporaryDirectory(dir='build') as tmp:
        program = Path(tmp) / 'linux-pthread'
        subprocess.run(['gcc', '-O1', '-Wall', '-Wextra', '-Werror', '-fPIE', '-pie',
                        '-pthread', 'tests/progs/linux-pthread.c', '-o', program], check=True)
        apps.require(dynamic.headers(program.read_bytes(), 3), 'pthread PT_INTERP')
        run = subprocess.run([program], capture_output=True, timeout=8)
        apps.require((run.stdout, run.stderr, run.returncode) == (b'JOIN', b'', 0), repr(run))
        volume = dynamic.volume(Path(tmp) / 'lib.avfs', 'ok')
        serial = guest.run(qemu, kernel, [volume, program, program], 'avis-run fs test', shift=1)
        expected = rb'(APP BEGIN\nJOIN\nAPP EXIT 0 REAP [1-9][0-9]* OK\n){2}'
        apps.require(re.fullmatch(expected, serial), repr(serial))
        print('glibc pthread: invalid stack, 32 create/join, TLS, PID/TID, Linux = Avis x2', serial)


def probe(qemu, kernel):
    serial = guest.run(qemu, kernel, [ABI, ABI], 'avis-run', shift=1)
    for code in range(29):
        if serial == 2 * apps.success(ABI, b'', 'EXIT ' + str(code)):
            return 'thread ' + str(code) if code else 'OK'
    raise apps.Mismatch(repr(serial))


if __name__ == '__main__':
    signal.signal(signal.SIGALRM, apps.timeout)
    if sys.argv[1] == 'probe':
        result = probe(*sys.argv[2:4])
        print(result)
        sys.exit(int(result != 'OK'))
    program = Path('build/thread-group')
    run = subprocess.run([program], capture_output=True, timeout=5)
    apps.require((run.stdout, run.stderr, run.returncode) == (b'N', b'', 0), repr(run))
    print('Linux: invalid flags rejected, shared thread stack, PID/TID, TLS and clear OK', flush=True)
    serial = guest.run(*sys.argv[1:3], [program, program], 'avis-run', shift=1)
    print('Avis:', repr(serial), flush=True)
    apps.require(serial == 2 * apps.success(program, run.stdout), 'thread-group contract')
    result = probe(*sys.argv[1:3])
    apps.require(result == 'OK', result)
    print('Avis: 32 pairs x2, private futex wait/wake, bitset, clear-tid, MAP_STACK, errors OK')
    check_pthread(*sys.argv[1:3])
    variants.run(sys.argv[3], sys.argv[1], __file__, CASES)
