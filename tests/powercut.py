"""Stop only this test's QEMU child halfway through publishing an AD02 or AD03 file."""
import json
from pathlib import Path
import re
import signal
import struct
import subprocess as sp
from tempfile import TemporaryDirectory
import time

import boot
from apps import require


def stop(qemu, directory, drive, program='build/disk-wide', batch=None):
    # AD02 and AD03 both run QEMU and GDB from the repository root.
    # A temporary directory may be absolute even for dir='build'.
    if directory.is_absolute():
        directory = directory.relative_to(Path.cwd())
    # Stop just before loading the 128-dword sector count. For the last
    # 128-sector batch in bank A, four left means half the file was written.
    dis = sp.check_output(['objdump', '-d', '--no-show-raw-insn',
                           '--disassemble=ata_io', 'avis-kernel'], text=True)
    location, = re.findall(r'^\s*([0-9a-f]+):\s+mov\s+\$0x80,%ecx$', dis, re.M)
    regs, values = ('$r10','$r9','$r8'), (161,4,1)
    if batch is not None:
        # Stop at entry, before the first sector of the second half.
        location, = re.findall(r'^([0-9a-f]+) <ata_io>:', dis, re.M)
        regs, values = ('$rdx','$rcx','$rsi'), (batch,128,1)
    condition = ' && '.join(f'{reg}=={value}' for reg,value in zip(regs,values))
    command = [
        qemu, '-machine', 'pc-i440fx-11.1,accel=tcg', '-cpu', boot.CPU, '-smp', '1',
        '-m', '128M', '-icount', 'shift=0', '-nodefaults', '-display', 'none',
        '-no-reboot', '-kernel', 'avis-kernel', '-initrd', program,
        '-append', 'avis-run disk', '-drive', f'file={drive},format=raw,if=ide',
        '-serial', f'file:{directory}/serial', '-qmp', 'stdio', '-S',
        '-chardev', f'socket,id=dbg,path={directory}/dbg,server=on,wait=off',
        '-gdb', 'chardev:dbg'
    ]
    marker = directory/'stopped'
    script = directory/'observe.gdb'
    script.write_text(f"""set confirm off
set pagination off
set architecture i386:x86-64
target remote {directory}/dbg
hbreak *0x{location} if {condition}
continue
python
import gdb, time
from pathlib import Path
if [int(gdb.parse_and_eval(r)) for r in {('$pc',)+regs!r}] == [0x{location},*{values!r}]:
    marker = Path('{marker}')
    marker.touch()
    for i in range(500):
        if not marker.exists():
            break
        time.sleep(.01)
end
quit
""")
    with sp.Popen(command, stdin=sp.PIPE, stdout=sp.PIPE, text=True) as vm:
        try:
            require('QMP' in json.loads(vm.stdout.readline()), 'powercut QMP')
            observer = ['gdb', '-nx', '-q', '-batch', 'avis-kernel', '-x', script]
            with sp.Popen(observer, stdout=sp.PIPE, stderr=sp.STDOUT, text=True) as watcher:
                try:
                    deadline = time.monotonic()+40
                    while watcher.poll() is None and not marker.exists() and time.monotonic() < deadline:
                        time.sleep(.02)
                    require(marker.exists(), 'no mid-write stop')
                    vm.kill()
                    require(vm.wait(timeout=3) == -signal.SIGKILL, 'power loss')
                    marker.unlink()
                    watcher.communicate(timeout=7)
                finally:
                    if watcher.poll() is None:
                        watcher.kill()
        finally:
            if vm.poll() is None:
                vm.kill()


def check(qemu, seed, bank, seal, boot, ok):
    with TemporaryDirectory(dir='build') as folder:
        directory = Path(folder)
        drive = directory/'private.img'
        drive.write_bytes(seed())
        signal.alarm(50)
        try:
            stop(qemu, directory, drive)
        finally:
            signal.alarm(0)
        data = drive.read_bytes()
        a, b = bytearray(data[:bank]), bytearray(data[bank:])
        half = bytes((17*i+(i>>8))%256 for i in range(2048))
        require(a[-4096:] == half+bytes(2048), 'partial data')
        require(a != seal(a.copy()) and b == seal(b.copy()), 'interrupted CRC')
        generations = [struct.unpack_from('<Q', v, 24)[0] for v in (a, b)]
        require(generations == [1, 2], 'interrupted generation')
        result = boot(qemu, 'avis-kernel', drive)
        require(ok(result, b'old') and drive.read_bytes() == data, 'previous snapshot')
        print('AD02 QEMU stopped after 2048/4096 bytes, CRC bad/good, reboot generation 2',
              result, flush=True)
