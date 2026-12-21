"""AD03 on private, disposable IDE images. The host recomputes every extent."""
from pathlib import Path
from tempfile import TemporaryDirectory
import re
import signal
import struct
import sys
import zlib

import ad03
from apps import require, timeout
import guest
import powercut
import variants

PROG = 'build/disk-large'
KERNEL = 'avis-kernel'
MIB = 1 << 20
SIZES = [16384,65536,262144,MIB+17]
ELF = Path('build/hello-libc')


def mode(number, arg=0):
    return struct.pack('<QQ',number,arg)


def pattern(n):
    return bytes((17*i+(i>>8)+(i>>16))%256 for i in range(n))


def boot(qemu, kernel, path, reading=False, inspect=False):
    trace = []
    out = guest.run(qemu,kernel,[PROG],'avis-run disk'+(' read' if reading else ''),
                    ['-drive',f'file={path},format=raw,if=ide'],shift=0,fd=0 if inspect else None,
                    observe=('',trace) if inspect else None)
    m = re.fullmatch(rb'APP BEGIN\n(Merhaba\n)?\nAPP EXIT (\d+) REAP \d+ OK\n',out)
    require(m is not None,repr(out))
    if inspect:
        # The boundary probes must reach a real exit syscall. Cross-check
        # the program's console byte count and exit status against COM1.
        require(trace[0].count('STARTFD\n')==1 and
                re.findall(r'^STATUS (-?\d+)$',trace[0],re.M)==[m[2].decode()] and
                sum(int(n) for n in re.findall(r'^FD 1 (\d+)$',trace[0],re.M))==len(m[1] or b''),
                'exec stream mismatch '+trace[0][-180:])
    return 'exec' if m[1] and m[2]==b'0' else 'exit '+m[2].decode()


def inspect(bank, generation):
    assert_seal = bytearray(bank[:ad03.META])
    require(ad03.seal(assert_seal)==bank[:ad03.META] and bank[:6]==b'AD03\x03!', 'header CRC')
    bits,gen = struct.unpack_from('<QQ',bank,16)
    require(gen==generation and struct.unpack_from('<Q',bank,40)[0]*512==len(bank), 'geometry')
    result = {}
    next_byte = ad03.META
    for i in range(1,33):
        k = 512*i
        if not bits & (1<<i):
            require(not any(bank[k:k+512]),'unused inode')
            continue
        name = bank[k+16:k+16+bank[k+2]].decode()
        size,first,crc = struct.unpack_from('<QQI',bank,k+64)
        require(first*512==next_byte and name not in result,'extent order')
        end = next_byte+size
        rounded = (end+511)//512*512
        require(rounded<=len(bank) and not any(bank[end:rounded]),'extent bounds or padding')
        require(zlib.crc32(bank[next_byte:rounded])==crc, 'payload CRC')
        result[name] = bank[next_byte:end]
        next_byte = rounded
    return result


def persistence(qemu, root):
    p = root/'multi.img'
    files = {'mode':mode(1),'run':ELF.read_bytes()}
    files.update({f'other{i}':bytes([i])*513 for i in range(26)})
    files.update({f'f{i}':b'' for i in range(4)})
    ad03.create(p,8192,files)
    require(boot(qemu,KERNEL,p)=='exit 0','large write')
    raw = p.read_bytes()
    for i,n in enumerate(SIZES):
        files[f'f{i}'] = pattern(n)
    require(inspect(raw[:4*MIB],5)==files,'unpatched files')
    final = bytearray(files['f3'])
    final[65533:65540] = b'updated'
    files['f3'] = bytes(final)
    require(inspect(raw[4*MIB:],6)==files,'patched files')
    require(boot(qemu,KERNEL,p,True)=='exec' and p.read_bytes()==raw,'reboot/exec')
    print('AD03 8 MiB, 32 files, byte comparison',SIZES,'patch at 65533, reboot, exec',ELF.stat().st_size,'Merhaba')
    for corruption in ('payload','header','both'):
        bad = bytearray(raw)
        bad[4*MIB+(32 if corruption=='header' else ad03.META+1024)] ^= 1
        if corruption=='both':
            bad[ad03.META+1024] ^= 1
        p.write_bytes(bad)
        # The old bank differs exactly at the patch. Detect it in the guest.
        want = 'exit 5' if corruption=='both' else 'exit 23'
        require(boot(qemu,KERNEL,p,True)==want and p.read_bytes()==bad,corruption)
    print('AD03 header/payload damage -> previous generation, both invalid -> EIO, unchanged')


def reuse(qemu, root):
    p = root/'capacity.img'
    n = 3072
    room = (n-34)*512
    files = {'mode':mode(2,room),'all':b''}
    ad03.create(p,n,files)
    with p.open('ab') as f:
        f.write(b'!'*512)
    require(boot(qemu,KERNEL,p)=='exit 0','full/write')
    raw = p.read_bytes()
    files['all'] = pattern(room)
    require(inspect(raw[:n*512],3)==files,'ENOSPC changed files')
    require(boot(qemu,KERNEL,p,True)=='exit 0','full/read/reuse')
    raw = p.read_bytes()
    files['all'] = b''
    require(inspect(raw[:n*512],9)==files and raw[-512:]==b'!'*512,'unlink or trailing sector')
    print('AD03 odd image, append, ENOSPC at',room,'reboot, O_TRUNC, reuse, zero growth, unlink, overflow OK')


def interrupt(qemu, root):
    p = root/'loss.img'
    n = 3072
    files = {'mode':mode(3),'all':b'\xaa'*MIB}
    ad03.create(p,n,files)
    initial = p.read_bytes()
    powercut.stop(qemu,root,p,PROG,n+34+1024)
    torn = p.read_bytes()
    base = (n+34)*512
    payload = pattern(MIB)
    require(torn[:n*512]==initial[:n*512] and torn[n*512:n*512+512]==bytes(512)
            and torn[base:base+MIB]==payload[:MIB//2]+bytes(MIB//2),'partial write')
    require(boot(qemu,KERNEL,p,True)=='exit 0' and p.read_bytes()==torn,'recovery')
    require(boot(qemu,KERNEL,p)=='exit 0','complete write')
    files['all'] = payload
    require(inspect(p.read_bytes()[n*512:],2)==files,'new generation')
    print('AD03 QEMU SIGKILL after 524288/1048576, reboot all old bytes, retry all new bytes')


E = 'src/extents.goose'
D = 'src/disk.goose'
A = 'arch/x86_64/ata.S'
CASES = [
    ('geometry',E,'elf64(data,40) != bank_size as u64 || ','','exit 0'),
    ('generation',E,' || elf64(data,24) == 0','','exit 0'),
    ('header-crc',E,'elf32(data,32) != crc(data) || ','(bank > 1 && elf32(data,32) != crc(data)) || ','exit 0'),
    ('content-crc',E,'if checksum != elf32(data,k+80)','if size == 0 && checksum != elf32(data,k+80)','exit 0'),
    ('overlap',E,'if elf64(data,k+72) != next as u64','if elf64(data,k+72) > next as u64','exit 0'),
    ('extent-end',E,'(bank_size-next)*BLOCK','(bank_size-next+1)*BLOCK','exit 0'),
    ('link-bound',E,'size >= PATH_CAP','size >= PATH_CAP-1','exit 5'),
    ('generation-wrap',E,'gen == ~0 || ','gen == ~0 { return true; } if ','exit 51'),
    ('file-growth',D,'c > (room-pos) as u64','c > (room-pos+1) as u64','exit 60'),
    ('truncate-growth',D,'packed && b > space_left(id)','packed && b > 1+space_left(id)','exit 61'),
    ('link-growth',D,'packed && target_len > space_left(id)','packed && target_len > disk_room()','exit 62'),
    ('offset-wrap',D,'pos > room || ','','exit 57'),
    ('shrink-padding',E,'batch[valid+x] = 0;', 'batch[valid+x] = 1;','exit 65'),
    ('rank-bank',D,'if first > last { 0 } else { 1 }','if first < last { 0 } else { 1 }','exit 6'),
    ('tie-conflict',D,'else if first == last && !same','else if false','exit 0'),
    ('tie-left-bad',D,'if read_snapshot(data,0,same) != 0','if read_snapshot(data,0,same) == 0','exit 5'),
    ('tie-clean',E,'scratch[j] != bytes[i+j]','scratch[j] == bytes[i+j]','exit 5'),
    ('exec-stage',D,'pages > MAX_LOAD_PAGES','pages >= 256','exit 55'),
    ('exec-oversize',E,'node.size > MAX_FILE { return -8;', 'node.size > MAX_FILE { return -12;','exit 55'),
    ('exec-limit',E,'node.size > MAX_FILE','node.size >= MAX_FILE','exit 55'),
    ('exec-crc',E,'sum == elf32(data,id*BLOCK+80)','sum != elf32(data,id*BLOCK+80)','exit 55'),
    ('ata-high',A,'shr $24,%eax','xor %eax,%eax','exit 5'),
    ('ata-width',A,'cmp 200(%r8),%rax\n    jne .Lerror','cmp 200(%r8),%rax\n    nop','exit 0'),
]


def probe(qemu,kernel,label):
    with TemporaryDirectory(dir='build') as tmp:
        p = Path(tmp)/'probe.img'
        n = 302
        room = (n-34)*512
        files = {'mode':mode(0),'all':b'abc'}
        want = 'exit 0'
        gen = 1
        if label.startswith('tie-'):
            # Compare across multiple batches including a short last sector.
            # The unused suffix is outside the snapshot and may differ.
            files['all'] = b'Z' * (2*65536+1)
            left = ad03.snapshot(n,files,9).ljust(n*512,b'\0')
            right = left.copy()
            right[-1] = 1
            if label == 'tie-conflict':
                right = ad03.snapshot(n,{**files,'extra':b'saved'},9).ljust(n*512,b'\0')
                want = 'exit 5'
            elif label in ('tie-left-bad','tie-right-bad'):
                damaged = left if label == 'tie-left-bad' else right
                damaged[ad03.META+512+2*65536] ^= 1
            pair = left+right
            p.write_bytes(pair)
            out = boot(qemu,kernel,p)
            require(pair == p.read_bytes(),label+' changed disk')
            return out,want
        if label=='rank-bank':
            pair=b''.join(ad03.snapshot(n,fs,ver).ljust(n*512,b'\0')
                          for fs,ver in ((files,4),({'all':b'abc'},3)))
            p.write_bytes(pair)
            out=boot(qemu,kernel,p)
            require(pair==p.read_bytes(),'rank changed disk')
            return out,want
        if label in ('file-growth','truncate-growth','link-growth'):
            files = {'mode':mode(8,room),'all':bytes(room)}
        elif label=='offset-wrap':
            files['mode'] = mode(7)
        elif label=='shrink-padding':
            files = {'mode':mode(9),'all':b'{'*8193}
        elif label=='generation-wrap':
            gen = (1<<64)-1
            files['mode'] = mode(4)
        elif label.startswith('exec-'):
            extra = int(label=='exec-oversize')
            payload = ELF.read_bytes() if label in ('exec-crc','exec-stage') else Path('build/large-elf').read_bytes()
            limit = MIB if label in ('exec-crc','exec-stage') else 16*MIB
            require(len(payload) <= limit and (limit==MIB or len(payload)>15*MIB),'file size')
            n = limit//512+64
            files = {'mode':mode(5+extra),'run':payload.ljust(limit+extra,b'\0')}
            if not extra:
                want = 'exec'
        elif label in ('ata-high','ata-width'):
            # Sparse devices. Read only the sector ranges used by the fixture.
            n = 0x1000001 if label=='ata-high' else 0x7ffffff
            with p.open('xb') as out:
                if label=='ata-high':
                    out.seek(n*512)
                else:
                    want = 'exit 5'
                out.write(ad03.snapshot(n,files))
                out.truncate((2*n+(2 if label=='ata-width' else 0))*512)
            return boot(qemu,kernel,p),want
        elif label=='link-bound':
            files['all'] = b'z'*1024
        else:
            want = 'exit 5'
        bank = ad03.snapshot(n,files,gen)
        if label=='geometry':
            struct.pack_into('<Q',bank,40,n+1)
        elif label=='generation':
            struct.pack_into('<Q',bank,24,0)
        elif label=='overlap':
            struct.pack_into('<QI',bank,1024+72,33,zlib.crc32(bytes(512)))
        elif label in ('extent-end','size-wrap'):
            struct.pack_into('<Q',bank,1024+64,room+1 if label=='extent-end' else (1<<64)-1)
            struct.pack_into('<I',bank,1024+80,zlib.crc32(bank[-512:]+bytes(room)))
        elif label=='link-bound':
            bank[1024] = 3
        ad03.seal(bank)
        if label=='content-crc':
            bank[-512] ^= 1
        if label=='header-crc':
            bank[32] ^= 1
        initial = bank.ljust(2*n*512,b'\0')
        p.write_bytes(initial)
        out = boot(qemu,kernel,p,inspect=label in ('exec-oversize','exec-limit'))
        if out==want and label!='shrink-padding':
            require(initial==p.read_bytes(),label+' changed disk')
        return out,want


if __name__=='__main__':
    signal.signal(signal.SIGALRM,timeout)
    if sys.argv[1]=='probe':
        result,expected = probe(*sys.argv[2:])
        print('OK' if result==expected else result)
        sys.exit(int(result!=expected))
    goose,qemu = sys.argv[1:]
    with TemporaryDirectory(dir='build') as folder:
        root = Path(folder)
        persistence(qemu,root)
        reuse(qemu,root)
        interrupt(qemu,root)
    for name in ['size-wrap','tie-conflict','tie-clean','tie-left-bad','tie-right-bad']:
        result,expected = probe(qemu,KERNEL,name)
        require(result==expected,(name,result,expected))
        print('AD03',name,result,'unchanged',flush=True)
    variants.run(goose,qemu,__file__,CASES)
