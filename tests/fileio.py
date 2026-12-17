"""Linux references and two real guest loads against one AVFS image."""
from pathlib import Path
from tempfile import TemporaryDirectory
import hashlib
import os
import random
import re
import resource
import signal
import struct
import subprocess as sp
import sys

import apps
from apps import BUILD, HELLO, require

IMAGE = BUILD / 'root.avfs'
ROOT = BUILD / 'reference'
FILES = {'line': b'Merhaba\n', 'empty': b'', 'plain': b'no newline',
         'binary': random.Random(0x41564953).randbytes(65536)}
READ = BUILD / 'hello-read'
RAW = BUILD / 'read-contract'


def fixture():
    ROOT.mkdir(exist_ok=True)
    records = [(0, 1, name, data) for name, data in FILES.items()]
    records += [(0, 2, 'dir', b''), (0, 3, 'loop', b'loop'), (0, 3, 'alias', b'dir/../line')]
    header = struct.pack('<4sII', b'AVFS', 1, len(records))
    contents = b''
    for parent, kind, name, data in records:
        header += struct.pack('<4I64s', parent,kind,len(name),len(data),name.encode())
        contents += data
        path = ROOT / name
        if kind == 3:
            if path.is_symlink():
                assert os.readlink(path) == data.decode()
            else:
                path.symlink_to(data.decode())
        elif kind == 2:
            path.mkdir(exist_ok=True)
        else:
            assert not path.is_symlink()
            path.write_bytes(data)
            path.chmod(0o644)
    IMAGE.write_bytes(header+contents)


class Writes:
    def entry(self, work, sym):
        return 'printf "STARTIO\\n"'

    def release(self, work, sym):
        return ''

    def __call__(self, work, sym):
        return f'''hbreak *{sym['app_syscall']}
commands
silent
if $rax == 1
  printf "IO %ld %ld\\n", $rdi, $rdx
end
continue
end
'''

    def check(self, work, sym, output, low):
        return [[(int(a),int(b)) for a,b in re.findall(r'^IO (\d+) (\d+)$', part, re.M)]
                for part in output.split("STARTIO\n")[1:]]


def limits():
    resource.setrlimit(resource.RLIMIT_NOFILE,(32,32))


def native(prog, arg=None):
    p = sp.run([prog.name]+([] if arg is None else [arg]), executable=prog.resolve(),
               cwd=ROOT, capture_output=True, timeout=5, preexec_fn=limits)
    return p.stdout,p.stderr,p.returncode


def guest(qemu, kernel, progs, arg, image=IMAGE):
    return apps.run(qemu,kernel,[image,*progs],inspect=Writes(),fs_arg=arg)


def compare(qemu,kernel,prog,arg,expected,after=False):
    for _ in range(2):
        linux = native(prog,None if prog.name.endswith('-contract') else arg)
        require(linux == expected, f'Linux {prog.name} {arg}: {linux[0][:32]!r} {linux[1:]!r}')
    progs = [prog, HELLO if after else prog]
    serial,_,calls,_ = guest(qemu,kernel,progs,arg)
    require(len(calls)==2, 'two loads')
    for idx,writes in enumerate(calls):
        out,err,status = native(HELLO) if after and idx else linux
        require(serial.startswith(b'APP BEGIN\n'), f'no start {serial[:80]!r}')
        serial = serial[10:]
        streams = {1:bytearray(),2:bytearray()}
        for fd,n in writes:
            require(fd in streams and n<=len(serial), 'write size or fd')
            streams[fd] += serial[:n]
            serial = serial[n:]
        end = re.match(rb'\nAPP EXIT (\d+) REAP ([1-9]\d*) OK\n',serial)
        require(end is not None, f'{prog.name} exit {serial[:70]!r}')
        require((streams[1],streams[2],int(end[1])) == (out,err,status),
                f'{prog.name} mismatch exit={int(end[1])} stderr={streams[2][:50]!r}')
        serial = serial[end.end():]
    require(not serial, 'extra output')
    label = repr(arg) if len(arg) <= 32 else f'{len(arg)} bytes ...{arg[-20:]}'
    print(prog.name,label, 'Linux = Avis', 'then good' if after else 'x2',
          len(linux[0]),hashlib.sha256(linux[0]).hexdigest(),linux[1:],flush=True)


def test(qemu,kernel):
    fixture()
    # Build the identical syscall sequence with a 1024-byte path for every
    # successful open, including the calls that fill all available handles.
    long_contract = BUILD / 'long-contract'
    source = Path('tests/progs/read-contract.S').read_bytes()
    marker = b'file: .asciz "line"'
    require(source.count(marker) == 1, 'read-contract data')
    expanded = source.replace(marker, b'file: .asciz "' + b'./'*510 + b'line"')
    sp.run(['gcc', '-nostdlib', '-static', '-s', '-no-pie',
            '-Wl,--build-id=none,-z,noexecstack', '-x', 'assembler', '-',
            '-o', long_contract], input=expanded, check=True, timeout=10)

    for long in (False, True):
        def path(name):
            if not long:
                return name
            pairs, odd = divmod(1024-len(name), 2)
            value = './'*pairs + '/'*odd + name
            require(len(value.encode()) == 1024, 'long path')
            return value

        for name,data in {**FILES,'alias':FILES['line'],'dir/../line':FILES['line']}.items():
            compare(qemu,kernel,READ,path(name),(data,b'',0))
        for name,code in [('unknown',2),('dir',21),('line/x',20),('loop',40),('x'*256,36)]:
            compare(qemu,kernel,READ,path(name),(b'',f'hata={code}\n'.encode(),1))
        compare(qemu,kernel,READ,path('unknown'),(b'',b'hata=2\n',1),True)
        compare(qemu,kernel,long_contract if long else RAW,'profile',(b'',b'',0))
        print('13 cases: 32 handles,', '1024 bytes' if long else 'original paths', flush=True)


if __name__=='__main__':
    signal.signal(signal.SIGALRM, apps.timeout)
    test(*sys.argv[1:])
