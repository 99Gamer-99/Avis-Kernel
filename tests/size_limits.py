"""Inspect all nine supervisor tables and every Ring 3 leaf of a 16 MiB LOAD."""
from pathlib import Path
import signal
import struct
import sys
from tempfile import TemporaryDirectory

import apps
import guest
import variants

ASM='arch/x86_64/application.S'
CASES=[
    ('module-last-nx',ASM,'inc %rax\n    mov %rax, module_pt',
     'inc %rax\n    cmp $4095,%ecx\n    jne 9f\n    btr $63,%rax\n9:  mov %rax, module_pt','module flags'),
    ('module-last-ro',ASM,'inc %rax\n    mov %rax, module_pt',
     'inc %rax\n    cmp $4095,%ecx\n    jne 9f\n    or $2,%rax\n9:  mov %rax, module_pt','module flags'),
    ('work-nx',ASM,'bts $63,%rsi\n    mov %rcx,%rdx','nop\n    mov %rcx,%rdx','work flags'),
    ('scratch-nx',ASM,'bts $63, %rax\n    mov %rax, scratch_pt',
     'cmp $4096,%ecx\n    jae 9f\n    bts $63,%rax\n9:  mov %rax, scratch_pt','scratch flags'),
    ('last-leaf-nx','src/application.goose','index+j, s.flags);',
     'index+j, if j == 4093 { 5 } else { s.flags });','leaf flags'),
]
MASK=0x000ffffffffff000

def probe(qemu,kernel,_):
    sym=apps.read_symbols(kernel)
    data=apps.HELLO.read_bytes()
    _,table,_=apps.header(data)
    with TemporaryDirectory(dir='build') as folder:
        root=Path(folder)
        image=root/'limit4096'
        image.write_bytes(apps.changed(data,(table+112+40,'Q',4094*4096)).ljust(16<<20,b'\0'))
        script='hbreak *module_window if $rsi==0\ncommands\nsilent\n'
        for name,start,count in [('module',sym['module_pt'],9),('work',sym['work_pt'],1),
                                 ('scratch',sym['scratch_pt'],9),('tables',0x200000,13)]:
            script+=f'dump binary memory {root/name} {start} {start+count*4096}\n'
        trace=[]
        output=guest.run(qemu,kernel,[image],'avis-run',shift=0,fd=0,
                         observe=(script+'continue\nend\n',trace))
        apps.require(output==b'APP BEGIN\nMerhaba\nAPP EXIT 0 REAP 4125 OK\n',repr(output))
        seen=set()
        for name,count,flags in [('module',4096,1),('scratch',4125,3),('work',208,3)]:
            raw=(root/name).read_bytes()
            entries=[x for x, in struct.iter_unpack('<Q',raw)]
            apps.require(not any(entries[count:]),name+' tail')
            for x in entries[:count]:
                if (x&~(MASK|0x60)) != (apps.NX|flags): return name+' flags'
                apps.require(x&MASK and x&MASK not in seen,name+' alias')
                seen.add(x&MASK)
            if name=='scratch': physical=[x&MASK for x in entries[:count]]
        pages=apps.expected_pages(image.read_bytes(),False,image.name)
        tables=(root/'tables').read_bytes()
        for va,(bits,_) in pages.items():
            i=0
            for shift in (39,30,21,12):
                entry,=struct.unpack_from('<Q',tables,i*4096+8*((va>>shift)&511))
                if (entry&~(MASK|0x60)) != (bits if shift==12 else 7): return 'leaf flags'
                i=physical.index(entry&MASK)
                apps.require((i>=13)==(shift==12),'page table/leaf alias')
        return 'OK'

if __name__=='__main__':
    signal.signal(signal.SIGALRM,apps.timeout)
    if sys.argv[1]=='probe':
        result=probe(*sys.argv[2:])
        print(result)
        sys.exit(int(result!='OK'))
    goose,qemu=sys.argv[1:]
    variants.run(goose,qemu,__file__,CASES)
