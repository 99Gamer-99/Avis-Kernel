"""Compare guest RAM with the original payloads before exec and after cleanup."""
import hashlib
import struct
from pathlib import Path
from tempfile import TemporaryDirectory

import guest
from apps import require

SIZE = 1029 * 4096
SLOT = 2 * 1024 * 1024


def expected_files():
    data = {}
    for i in range(29):
        if i < 17:
            body = b''.join(hashlib.shake_256(struct.pack('<II', i, j)).digest(4096)
                            for j in range(15))
        else:
            pattern = b'avis boundary tests 0123456789 abcdefghijklmnopqrstuvwxyz\n'
            body = (pattern * 80)[:4096] * 10
        data[f'payload-{i:02}.bin'] = body
    data['AppRun'] = Path('build/AppRun').read_bytes()
    return data


def read_volume(full):
    require(int.from_bytes(full[16:24], 'little') == 2**33 - 1, 'allocation map')
    actual = {}
    offset = 33*512
    for i in range(2, 33):
        entry = full[i*512:i*512+512]
        kind, parent, width, n, mode = struct.unpack_from('<3BxHH', entry)
        n, = struct.unpack_from("<I",entry,80)
        name = entry[16:16+width].decode()
        if i == 2:
            require((kind, parent, name, n, mode) ==
                    (2, 1, 'avis-appimage-1-0', 0, 0o700), 'root directory')
            continue
        require(kind == 1 and parent == 2 and name not in actual, 'file metadata')
        require(mode == (0o700 if name == 'AppRun' else 0o600), 'file mode')
        actual[name] = full[offset:offset+n]
        require(n <= SLOT and offset+n <= 33*512+2*SLOT, 'RAM extent')
        offset += n
    require(not any(full[offset:]), 'uncleared tail')
    return actual


def verify(qemu, case):
    image = f'build/{case}.AppImage'
    launcher = 'build/avis-appimage'
    with TemporaryDirectory(dir='build') as folder:
        # At this entry the kernel page table is active. Read the entire
        # private volume at mkdirat, execve and parent exit_group.
        hooks = f"""
hbreak *avis_app_event
commands
silent
if *(unsigned long*)($rdi+120)==256
  set $num=*(unsigned long*)($rdi+112)
  if $num==258 || $num==59 || $num==231
    python
import gdb
num = int(gdb.parse_and_eval('$num'))
mem = gdb.selected_inferior().read_memory(0x14800000, {SIZE})
with open('{folder}/'+str(num),'ab') as f:
    f.write(bytes(mem))
    end
  end
end
continue
end
"""
        log = guest.run(qemu, 'avis-kernel', [image, launcher, launcher],
                        'avis-run tmp 42', fd=1, shift=2, observe=(hooks, []))
        require(log.count(b'APP EXIT 42 REAP') == 2, repr(log))

        def snapshot(n):
            data = (Path(folder)/str(n)).read_bytes()
            require(len(data) == SIZE*2 and data[:SIZE] == data[SIZE:], f'call {n}')
            return data[:SIZE]

        empty = snapshot(258)
        require(int.from_bytes(empty[16:24], 'little') == 3, 'start with root and tmp')
        files = read_volume(snapshot(59))
        require(files == expected_files(), 'extracted contents')
        require(snapshot(231) == empty, 'restore temporary volume before final wipe')
        print(case, 'x2', len(files), 'files', sum(map(len, files.values())),
              'bytes cmp=0, metadata and modes OK, restored', SIZE, 'bytes',
              hashlib.sha256(empty).hexdigest(), flush=True)
