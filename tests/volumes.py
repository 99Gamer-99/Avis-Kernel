"""Exercise the enlarged AVFS profile before and after mapping it."""
from pathlib import Path
from tempfile import TemporaryDirectory
import signal
import struct
import sys

import apps
import boot
import guest
import variants


CASES = [
    ('avfs-nodes','src/files.goose','var nodes: Node[33];','var nodes: Node[34];','33 accepted'),
    ('avfs-window','src/application.goose',
     'offset + last-first > window.len { return reject_image(44);',
     'offset + last-first > window.len { return reject_image(33);','wrong size code'),
    ('fs-physical-end','kernel.goose','end > 0x800000 { return 0xe605;',
     'end > 0x800000 { return 0xe606;','wrong end code'),
]


def volume(n, size):
    body = bytearray(struct.pack('<4sII',b'AVFS',1,n))
    for i in range(n):
        name = b'n%d' % i
        length = size-12-80*n if not i else 0
        body.extend(struct.pack('<4I64s',0,1,len(name),length,name))
    return body.ljust(size,b'\0')


def probe(qemu, kernel, case):
    with TemporaryDirectory(dir='build') as root:
        path = Path(root)/'volume'
        if case=='fs-physical-end':
            # Regardless of kernel size, this module alone ends above 8 MiB.
            path.write_bytes(bytes(8*1024*1024+1))
            class EarlyStop(Exception):
                pass
            def stopped(vm, log, tmp):
                _,code = boot.wait_idle(vm,apps.read_symbols(kernel))
                apps.require(b'APP BEGIN' not in log.read_bytes(),'unexpected application')
                raise EarlyStop(code)
            try:
                guest.run(qemu,kernel,[path,apps.HELLO],'avis-run fs line',action=stopped)
            except EarlyStop as err:
                code, = err.args
                apps.require(code in (0xe605,0xe606),hex(code))
                return 'OK' if code==0xe605 else 'wrong end code'
            raise RuntimeError('missing stop')
        n = 33 if case=='avfs-nodes' else 32
        path.write_bytes(volume(n,4194304+int(case=='avfs-window')))
        out = guest.run(qemu,kernel,[path,apps.HELLO],'avis-run fs line')
        if case=='avfs-window':
            apps.require(out in (b'ELF REJECT 44\n',b'ELF REJECT 33\n'),repr(out))
            return 'OK' if out==b'ELF REJECT 44\n' else 'wrong size code'
        if case=='avfs-nodes' and out==b'ELF REJECT 33\n':
            return 'OK'
        apps.require(out==apps.success(apps.HELLO),repr(out))
        return '33 accepted' if n==33 else 'OK'


def test(goose,qemu):
    for case in ['exact',*(c[0] for c in CASES)]:
        apps.require(probe(qemu,'avis-kernel',case)=='OK',case)
    print('AVFS 32 records in 4 MiB accepted, 33 records, 4 MiB+1 and end above 8 MiB rejected',flush=True)
    variants.run(goose,qemu,__file__,CASES)


if __name__=='__main__':
    signal.signal(signal.SIGALRM,apps.timeout)
    if sys.argv[1]=='probe':
        result=probe(*sys.argv[2:])
        print(result)
        sys.exit(int(result!='OK'))
    test(*sys.argv[1:])
