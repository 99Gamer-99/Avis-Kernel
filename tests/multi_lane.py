"""Check publication, futex queues, TLS and full pool reuse on UP and SMP."""
from pathlib import Path
from tempfile import TemporaryDirectory
import re
import subprocess
import sys
import dynamic
import apps
import guest

program = Path('build/multi-lane')
for cpus in (1, 2):
    out = guest.run(*sys.argv[1:3], [program, program], 'avis-run',
                    shift=None, cpus=cpus)
    apps.require(out == 2 * apps.success(program, b''), repr(out))
    print(f'{cpus} vCPU: 15 workers x 3 rounds x 2 modules, EAGAIN, '
          'single + broadcast wake, TLS, TID cleanup and PFN return OK')

with TemporaryDirectory(dir="build") as folder:
    exe = Path(folder) / "multi-pthread"
    subprocess.run(["gcc", "-O1", "-Wall", "-Wextra", "-Werror", "-fPIE", "-pie",
                    "-pthread", "tests/progs/multi-pthread.c", "-o", exe], check=True)
    host = subprocess.run([exe], capture_output=True, timeout=6)
    apps.require((host.returncode, host.stdout, host.stderr) == (0, b"PASS", b""), repr(host))
    volume = dynamic.volume(Path(folder) / "lib.avfs", "ok")
    for cpus in (1, 2):
        # Each boot creates a fresh set of pending rseq and yield requests.
        # Every run must finish, including when the last helper yields first.
        boots = 4 if cpus == 2 else 1
        for _ in range(boots):
            out = guest.run(*sys.argv[1:3], [volume, exe, exe], "avis-run fs test",
                            shift=None, cpus=cpus)
            apps.require(re.fullmatch(rb"(APP BEGIN\nPASS\nAPP EXIT 0 REAP [1-9][0-9]* OK\n){2}", out),
                         repr(out))
        print(f"{cpus} vCPU: Linux = Avis, 4 simultaneous glibc pthreads x2 x{boots} boots, guarded stacks and TLS OK")
