"""Negative layout fixtures and independent physical samples in QEMU."""
from pathlib import Path
import subprocess as sp
import sys
from tempfile import TemporaryDirectory

import security
import variants

P = 'src/pages.goose'
PLAN = [
    ('metadata-module', 'hi > lo && lo < next', 'false && lo < next'),
    ('metadata-reserved', 'word32(low,at+20) != 1', 'false'),
    ('metadata-overflow', 'kind == 0 || !valid_span(base,size)', 'kind == 0 || size == 0'),
    ('metadata-low', 'top-need >= FIRST_PAGE*PAGE', 'top >= FIRST_PAGE*PAGE'),
    ('metadata-pt', 'pages+(pages+511)/512', 'pages'),
    ('metadata-owned', 'mark_pages(states,meta_base as u64,meta_end as u64,false);', ''),
    ('physical-width', ' || stop > ((1 as u64) << width)', ''),
    ('physical-window', 'stop > PAGE_LIMIT*PAGE || ', ''),
    ('reserved-byte', '(b + PAGE - 1) / PAGE', 'b / PAGE'),
]
LIVE = [
    ('high-owner','src/spaces.goose','cursor = 0x100000;', 'cursor = FIRST_PAGE;', 'Page entry'),
    ('pci-hole',P,'mark_pages(states,meta_base as u64,meta_end as u64,false);',
     'mark_pages(states,meta_base as u64,meta_end as u64,false); if states.len > 0x100000 { states[0xe0000] = FREE_PAGE; }',
     'PFN 0xe0000: unexpected state 1'),
    ('metadata-nx','arch/x86_64/spaces.S','bts $63,%rdi','nop','Metadata PTE'),
]


def plan(goose):
    for label,old,new in PLAN:
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            security.copy_sources(root)
            security.edit(root,(P,old,new))
            for broken in (True, False):
                if not broken:
                    (root/P).write_bytes(Path(P).read_bytes())
                result = sp.run([goose,'run','-g','tests.goose'], cwd=root,
                                capture_output=True,text=True,timeout=30)
                detail = result.stdout+result.stderr
                if result.returncode != int(broken) or (broken and
                   ('assert failed' not in detail or 'at test_layout' not in detail)):
                    raise RuntimeError((label,broken,detail))
        print(f'{label} | test_layout | 1 -> 0',flush=True)


if __name__ == '__main__':
    if sys.argv[1] == 'probe':
        qemu,kernel,label = sys.argv[2:]
        expected = next(row[-1] for row in LIVE if row[0]==label)
        ram = '128' if label=='metadata-nx' else '4096'
        r = sp.run([sys.executable,'tests/boot.py',qemu,kernel,'--ram',ram],
                   capture_output=True,text=True,timeout=42)
        if r.returncode == 1 and expected in r.stderr and 'RAX=0x41564953' in r.stdout:
            print(expected)
            sys.exit(1)
        if r.returncode:
            raise RuntimeError((r.stdout[-400:],r.stderr))
        print('OK')
    else:
        goose,qemu = sys.argv[1:]
        plan(goose)
        variants.run(goose,qemu,__file__,LIVE)
