"""Compile a single isolated change and require a specific failing observation."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from tempfile import TemporaryDirectory
import os
import subprocess as sp
import sys

import security


def run(goose, qemu, script, cases, fixture=None, image='avis-kernel'):
    def check(case):
        label, path, old, new, expected = case
        with TemporaryDirectory() as tmp:
            work = Path(tmp)
            security.copy_sources(work)
            reference = Path(image)
            if fixture:
                security.edit(work, fixture)
                sp.run(['make','-s','GOOSE='+goose],cwd=work,timeout=45,check=True)
                reference = work/'fixture'
                (work/image).rename(reference)
            original = (work/path).read_bytes()
            security.edit(work, (path,old,new))
            for broken in (True,False):
                if not broken:
                    (work/path).write_bytes(original)
                sp.run(['make','-s','GOOSE='+goose],cwd=work,timeout=45,check=True)
                kernel = work/image
                # Instruction injection can change page-aligned symbol addresses.
                # Resolve the exact failure from the linked image before the probe.
                if broken and callable(expected):
                    expected = expected(kernel)
                    if not isinstance(expected,str) or not expected or expected == 'OK':
                        raise ValueError('invalid failure expectation for '+label)
                if not broken and kernel.read_bytes() != reference.read_bytes():
                    raise RuntimeError('rebuild differs')
                phase = label + ('/broken' if broken else '/restored')
                result = sp.run([sys.executable,'-B',script,'probe',qemu,kernel,label],
                                env=dict(os.environ,AVIS_TEST_PHASE=phase),
                                capture_output=True,timeout=50,text=True)
                if result.returncode != int(broken) or result.stdout.strip() != (expected if broken else 'OK'):
                    raise RuntimeError((phase,result.returncode,result.stdout,result.stderr))
        return f'{label} | {expected} | 1 -> 0'
    with ThreadPoolExecutor(3) as pool:
        for line in pool.map(check,cases):
            print(line,flush=True)
