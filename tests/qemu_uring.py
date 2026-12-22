#!/usr/bin/env python3
"""Opt-in QEMU launcher for comparing IDE AIO backends on Linux."""
import os
from pathlib import Path
import sys


def main(args):
    drives = [i + 1 for i, opt in enumerate(args[:-1]) if opt == '-drive'
              and args[i + 1].startswith('if=ide,index=0,format=raw,file=')]
    if len(drives) != 1 or ',aio=' in args[drives[0]]:
        raise SystemExit('expected one Avis IDE boot drive with no explicit AIO mode')
    # Preserve the image, cache, flush policy, guest clock and CPU settings.
    args[drives[0]] += ',aio=io_uring'
    local = Path('../avis-tools/qemu-system-x86_64')
    qemu = str(local) if local.is_file() else 'qemu-system-x86_64'
    os.execvp(qemu, [qemu, *args])


if __name__ == '__main__':
    main(sys.argv[1:])
