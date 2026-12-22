"""Distinguish vCPU placement from simultaneous user-mode progress."""
from pathlib import Path
import re
import sys
import time

import apps
import boot
import guest


def observe(vm, log, tmp):
    # No inference from elapsed time. Pause both CPUs for each observation.
    deadline = time.monotonic() + 6
    while time.monotonic() < deadline:
        time.sleep(.001)
        if not log.exists():
            continue
        data = log.read_bytes()
        if b'APP EXIT' in data or b'APP FAULT' in data:
            break
        if b'APP BEGIN' not in data:
            continue
        boot.monitor(vm, 'stop')
        try:
            apps.require(boot.monitor(vm, 'query-status')['status'] == 'paused', 'running snapshot')
            regs = [boot.monitor(vm, 'human-monitor-command',
                                 **{'command-line': 'info registers', 'cpu-index': i})
                    for i in range(2)]
            if all('CPL=3' in row and boot.register(row, 'R14') == 0x41564953 for row in regs):
                sample = {boot.register(row, 'R12'): boot.register(row, 'R13') for row in regs}
                if sample.keys() == {0, 1}:
                    if samples and all(sample[i] < samples[-1][i] for i in (0, 1)):
                        samples.append(sample)
                        return
                    samples[:] = [sample]
        finally:
            boot.monitor(vm, 'cont')


if __name__ == '__main__':
    program = Path('build/cpu-work')
    parallel = sys.argv[3:] == ['parallel']
    samples = []
    for cpus in (1, 2):
        out = guest.run(sys.argv[1], sys.argv[2], [program, program], 'avis-run',
                        shift=None, cpus=cpus, action=observe if parallel and cpus == 2 else None)
        print(f'{cpus} vCPU', repr(out), flush=True)
        ids = re.findall(rb'APP BEGIN\n([01]{2})\nAPP EXIT 0 REAP [1-9][0-9]* OK\n', out)
        apps.require(len(ids) == 2 and out == b''.join(apps.success(program, pair) for pair in ids),
                     'missing user-mode result or incorrect page count')
        if parallel and cpus == 2:
            print('Both in user mode, remaining increments:', samples, flush=True)
            apps.require(len(samples) == 2, 'no simultaneous progress observed')
        apps.require(all(sorted(pair) == list(b'00' if cpus == 1 else b'01') for pair in ids),
                     'user-mode APIC IDs do not cover configured CPUs')
