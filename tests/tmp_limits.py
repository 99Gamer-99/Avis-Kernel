"""Exercise input and RAM-file boundaries in the actual guest."""
from pathlib import Path
import re
import signal
import sys
from tempfile import TemporaryDirectory
import apps
import guest
import variants

CASES=[
    ('package-cap','src/application.goose','last-first > PACKAGE_MAX { return reject_image(33);',
     'last-first > PACKAGE_MAX { return reject_image(44);','wrong package error'),
    ('tmp-cap','src/disk.goose','b > disk_room() as u64 { return -27;',
     'b > disk_room() as u64 { return -22;','wrong truncate error')
]


def probe(qemu,kernel,name):
    with TemporaryDirectory(dir='build') as root:
        path=Path(root)/'image'
        path.write_bytes(bytes(2097152+int(name=='package-cap')))
        out=guest.run(qemu,kernel,[path,'build/tmp-limit','build/tmp-limit'],'avis-run tmp',fd=0)
        if name=='package-cap':
            apps.require(out in (b'ELF REJECT 33\n',b'ELF REJECT 44\n'),repr(out))
            return 'OK' if out==b'ELF REJECT 33\n' else 'wrong package error'
        apps.require(re.fullmatch(rb'(APP BEGIN\n\nAPP EXIT [01] REAP \d+ OK\n){2}',out),repr(out))
        return 'OK' if out.count(b'EXIT 0 ')==2 else 'wrong truncate error'


if __name__=='__main__':
    signal.signal(signal.SIGALRM,apps.timeout)
    if sys.argv[1]=='probe':
        verdict=probe(*sys.argv[2:])
        print(verdict)
        sys.exit(int(verdict!='OK'))
    goose,qemu=sys.argv[1:]
    for case in CASES:
        apps.require(probe(qemu,'avis-kernel',case[0])=='OK',case[0])
    print('module 2097152 accepted / 2097153 rejected, tmp file 61440 / 61441 EFBIG x2',flush=True)
    variants.run(goose,qemu,__file__,CASES)
