"""New calls must behave like the same freestanding ELF on Linux."""
from pathlib import Path
import subprocess
import sys
import apps
import guest

failed = []
for name in ('rseq-abi', 'signal-handler'):
    program = Path('build')/name
    host = subprocess.run([program], timeout=5, capture_output=True)
    apps.require((host.returncode, host.stdout, host.stderr) == (0, b'', b''), repr(host))
    out = guest.run(sys.argv[1], sys.argv[2], [program, program], 'avis-run', shift=1)
    print(name, 'Linux exit 0, Avis', repr(out), flush=True)
    if out != 2 * apps.success(program, b''):
        failed.append(name)
apps.require(not failed, 'Linux ABI mismatch: ' + ', '.join(failed))
