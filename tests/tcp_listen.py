"""Linux and Avis must both pass all six cases on two independent launches."""
from pathlib import Path
import re
import subprocess
import sys

import apps
import guest

labels = ('accept', 'backlog=2', 'accept4 flags', 'accept4 invalid', 'SHUT_WR', 'shutdown invalid')
program = Path('build/tcp-listen')
for _ in range(2):
    host = subprocess.run([program], capture_output=True, timeout=6)
    apps.require((host.stdout, host.stderr, host.returncode) == (b'000\n' * len(labels), b'', 0),
                 repr(host))
print('Linux x2 OK', labels, flush=True)
out = guest.run(sys.argv[1], sys.argv[2], [program, program], 'avis-run', shift=1, fd=1)
print('Avis', repr(out), flush=True)
loads = re.findall(rb'APP BEGIN\n((?:\d{3}\n){6})\nAPP EXIT (\d+) REAP [1-9]\d* OK\n', out)
apps.require(len(loads) == 2 and loads[0] == loads[1], repr(out))
for label, code in zip(labels, loads[0][0].splitlines()):
    print(label, 'Linux 0, Avis', int(code), flush=True)
apps.require(re.fullmatch(rb'(APP BEGIN\n(?:000\n){6}\nAPP EXIT 0 REAP [1-9]\d* OK\n){2}', out),
             'TCP listener behaviour differs from Linux')
