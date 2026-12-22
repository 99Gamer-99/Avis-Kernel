"""Compare installed distribution binaries with two isolated AVFS launches."""
from hashlib import sha256
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory

from apps import require
import dynamic
import guest


CASES = (
    ('seq', '3', 0, b'1\n2\n3\n'),
    ('seq', 'bad', 1, b'invalid floating point argument'),
    ('printf', 'OK', 0, b'OK'),
    ('printf', '%', 1, b'invalid conversion specification'),
    ('env', '--version', 0, b'env (GNU coreutils)'),
    ('env', '--ignore-signal=INVALID', 125, b'invalid signal'),
)


def compare(qemu, kernel, volume, name, arg, status, fragment):
    # Match the basename passed by Avis. Do not forward the host environment.
    binary = Path('/usr/bin') / name
    data = binary.read_bytes()
    require(data[:6] == b'\x7fELF\x02\x01' and dynamic.headers(data, 3), name + ' PT_INTERP')
    ref = subprocess.run([name, arg], executable=binary, env={}, capture_output=True, timeout=5)
    body, unused = (ref.stderr, ref.stdout) if status else (ref.stdout, ref.stderr)
    require(ref.returncode == status and not unused and fragment in body, repr(ref))
    fd = 2 if status else 1
    serial = guest.run(qemu, kernel, [volume, binary, binary], 'avis-run fs ' + arg, shift=1, fd=fd)
    block = b'APP BEGIN\n' + body + f'\nAPP EXIT {status} REAP '.encode()
    # Address randomisation changes the page count. guest.run checks actual reclamation.
    require(re.fullmatch((re.escape(block) + rb'[1-9][0-9]* OK\n') * 2, serial), repr(serial))
    require(data == binary.read_bytes(), name + ' changed during run')
    print(name, arg, sha256(data).hexdigest(), 'Linux = Avis x2', 'fd', fd, 'exit', status)


if __name__ == '__main__':
    with TemporaryDirectory(dir='build') as tmp:
        volume = dynamic.volume(Path(tmp) / 'linux.avfs', 'ok')
        for case in CASES:
            compare(*sys.argv[1:], volume, *case)
