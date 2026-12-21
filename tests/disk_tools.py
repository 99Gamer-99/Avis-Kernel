"""Offline image inspection, non-destructive conversion and guest compatibility."""
from pathlib import Path
import json
import signal
import struct
import subprocess as sp
import sys
import tempfile
import zlib

import ad03
import apps
from apps import require
import disk
import wide

TOOL = Path('tools/avis_disk.py')
SECTORS = 580
HALF = SECTORS*256


def invoke(tool, *args, rc=0):
    p = sp.run([sys.executable,'-B',tool,*args],capture_output=True,text=True,timeout=8)
    require(p.returncode == rc, (args,p.returncode,p.stdout,p.stderr))
    return json.loads(p.stdout)


def nested():
    data = disk.reference()
    data[7] |= 10
    struct.pack_into('<3Bx5H2x48s',data,512,2,0,1,0,0o750,1200,999,257,b'd')
    struct.pack_into('<3Bx5H2x48s',data,1536,3,1,2,7,0o777,1200,999,259,b'ln')
    data[1600:1607] = b'../data'
    return data


def link_pair(sectors, size):
    # The kernel accepts a 1024-byte target. Dropping that bank silently
    # selects the other file instead of flagging the generation conflict.
    left = ad03.snapshot(sectors,{'ln':b'a'*size,'saved':b'left'},9)
    left[512] = 3
    right = ad03.snapshot(sectors,{'other':b'right'},9)
    return ad03.seal(left).ljust(sectors*512,b'\0')+right.ljust(sectors*512,b'\0')


def check_copy(src, dest, old):
    raw = src.read_bytes()
    data = dest.read_bytes()
    require(len(data) == HALF*2,'wrong size')
    for b in (0,1):
        bank = data[b*HALF:(b+1)*HALF]
        head = bytearray(bank[:ad03.META])
        require(ad03.seal(head) == bank[:ad03.META] and head[:6] == b'AD03\x03!', 'metadata')
        require(struct.unpack_from('<Q',head,24)[0] == b+1,'generation')
        require(struct.unpack_from('<Q',head,16)[0] == (old[7] if len(old)==4096 else
                struct.unpack_from('<Q',old,16)[0]),'bitmap')
        cursor = ad03.META
        for i in range(1,8 if len(old)==4096 else 33):
            k = i*512
            if not old[k]:
                require(not any(head[k:k+512]), 'deleted')
                continue
            length = struct.unpack_from('<H',old,k+4)[0]
            start = k+64 if len(old)==4096 else (33+8*(i-1))*512
            body = old[start:start+length]+bytes(-length%512)
            require(head[k:k+4]==old[k:k+4] and head[k+6:k+64]==old[k+6:k+64],'inode copy')
            require(struct.unpack_from('<QQI',head,k+64)==(length,cursor//512,zlib.crc32(body)), 'extent')
            require(bank[cursor:cursor+len(body)]==body,'body')
            cursor += len(body)
    require(raw == src.read_bytes(), 'source changed')


def exercise(root,qemu):
    src, dest = root/'src', root/'dest'
    for label in ('magic','version','blocks','root','map','size','mode','block','linkcount',
                  'cycle','kind','width','parent','slash'):
        raw = disk.corrupt(label)
        src.write_bytes(raw)
        invoke(TOOL,'status',src,rc=1)
        invoke(TOOL,'convert',src,dest,rc=1)
        require(not dest.exists() and src.read_bytes()==raw,label)
    for n in (1023,1024,1025):
        pair = link_pair(SECTORS//2,n)
        src.write_bytes(pair)
        if n <= 1024:
            require('conflicting AD03' in invoke(TOOL,'status',src,rc=1)['error'],'valid link ignored')
        else:
            report = invoke(TOOL,'status',src)
            require(report['bank']==1 and report['integrity']=='recovered','excessive link accepted')
        require(src.read_bytes()==pair,'link probe modified the source')
    print('AD03 links 1023/1024 conflict, 1025 invalid, retained valid bank OK')
    src.write_bytes(nested())
    state = invoke(TOOL,'status',src)
    require(state['integrity']=='structure-only' and state['free_bytes']==4*448 and
            state['files']==1 and state['objects']==3 and state['data_bytes']==15,'AD01 status')
    invoke(TOOL,'convert',src,src,rc=1)
    invoke(TOOL,'convert',src,dest,'--sectors','578',rc=1)
    invoke(TOOL,'convert',src,dest,'--sectors',str(1<<28),rc=1)
    require(not dest.exists() and src.read_bytes()==nested(),'length')
    invoke(TOOL,'convert',src,dest,'--sectors',str(SECTORS))
    check_copy(src,dest,nested())
    require(disk.boot(qemu,'avis-kernel',dest,True)==disk.output(b'Merhaba\n',0)*2,'converted AD01')
    print('AD01 -> AD03 nested, owner, link, sparse IDs and QEMU read x2 OK')

    src.write_bytes(wide.seed())
    require(wide.ok(wide.boot(qemu,'avis-kernel',src,False),b'Merhaba'),'AD02 setup')
    original = src.read_bytes()
    state = invoke(TOOL,'status',src)
    require(state['format']=='AD02' and state['generation']==3 and state['files']==32 and
            state['free_bytes']==0 and state['used_bytes']==131072,'AD02 status')
    image = root/'new'
    invoke(TOOL,'convert',src,image,'--sectors',str(SECTORS))
    check_copy(src,image,original[:wide.BANK])
    require(wide.ok(wide.boot(qemu,'avis-kernel',image),b'Merhaba'),'converted AD02 exec')
    require(src.read_bytes()==original,'AD02 overwritten')
    prior = image.read_bytes()
    invoke(TOOL,'convert',src,image,rc=1)
    invoke(TOOL,'convert',image,root/'other',rc=1)
    require(not (root/'other').exists() and image.read_bytes()==prior,'overwrite')
    state = invoke(TOOL,'status',image)
    require(state['format']=='AD03' and state['generation']==2 and state['free_bytes']==
            HALF-ad03.META-4096-((Path('build/tiny').stat().st_size+511)//512)*512, 'AD03 status')
    for old,split,late in ((original,wide.BANK,0),(prior,HALF,1)):
        left = old[:split]
        right = bytearray(left)
        if late:
            right[-1] ^= 1
            src.write_bytes(left+right)
            require(invoke(TOOL,'status',src)['integrity']=='ok','unused AD03 space')
        right[518] ^= 1
        (ad03.seal if late else wide.seal)(right)
        src.write_bytes(left+right)
        require('conflicting AD0' in invoke(TOOL,'status',src,rc=1)['error'],'same generation')
        invoke(TOOL,'convert',src,root/'conflict',rc=1)
        require(src.read_bytes()==left+right and not (root/'conflict').exists(),'ambiguous conversion')
        torn = bytearray(old)
        torn[(33+30*8)*512 if late==0 else HALF+ad03.META] ^= 1
        src.write_bytes(torn)
        state = invoke(TOOL,'status',src)
        require(state['bank']==1-late and state['integrity']=='recovered','fallback')
        if late==0:
            recovered = root/'recovered'
            invoke(TOOL,'convert',src,recovered,'--sectors',str(SECTORS))
            check_copy(src,recovered,original[split:])
            require(wide.ok(wide.boot(qemu,'avis-kernel',recovered),b'old'),'recovered AD02')
        torn[(1-late)*split+32] ^= 1
        src.write_bytes(torn)
        invoke(TOOL,'status',src,rc=1)
        invoke(TOOL,'convert',src,root/'broken',rc=1)
        require(src.read_bytes()==torn and not (root/'broken').exists(),'failed conversion')
    print('AD02 -> AD03 all 32, QEMU exec, both fallback, both corrupt, no overwrite OK')
    src.write_bytes(original)
    # Real SIGKILL mid-bank and either side of atomic publication.
    for phase in ('second','publish','after'):
        code = """import os,signal,sys
from pathlib import Path
sys.path.insert(0,'tools')
import avis_disk as tool
phase=sys.argv[1]
snapshot,link=tool.snapshot,os.link
def kill():
    os.kill(os.getpid(),signal.SIGKILL)
def interrupted(entries,n,g):
    if g==2 and phase=='second': kill()
    return snapshot(entries,n,g)
def commit(a,b):
    if phase=='publish': kill()
    link(a,b)
    kill()
tool.snapshot=interrupted
os.link=commit
tool.convert(Path(sys.argv[2]),Path(sys.argv[3]),580)"""
        out = root/phase
        r = sp.run([sys.executable,'-B','-c',code,phase,src,out],timeout=8)
        require(r.returncode==-signal.SIGKILL and src.read_bytes()==original,'kill')
        require((out.read_bytes()==prior if phase=='after' else not out.exists()),phase)
    print('SIGKILL mid-conversion, before link and after link OK')


CASES = [
    ('host-parent','entries[parent].prefix[0] == 2','entries[parent].prefix[0] != 0', 'cycle'),
    ('host-length','size <= slot_size','size <= slot_size+72','size'),
    ('host-inode','node[12:14] == bytes([i,1])','node[13] == 1','block'),
    ('host-vector',"== tuple(range(sector,sector+8))","!= ()",'vector'),
    ('host-generation',"pair[0]['generation']","-pair[0]['generation']",'rank'),
    ('host-conflict','if len(good) == 2 and','if False and','conflict'),
    ('host-link','0 < size <= 1024','0 < size < 1024','link'),
    ('host-header','crc(data) == number(data,32,4)','True','crc'),
    ('host-extent','number(node,72) == cursor','number(node,72) >= cursor','extent'),
    ('host-data','checksum == number(node,80,4)','True','body'),
    ('host-capacity','free_bytes=capacity-used','free_bytes=capacity','free'),
    ('host-geometry','578 < sectors','578 <= sectors','geometry'),
    ('host-publish','os.link(temp.name,target)','os.replace(temp.name,target)','publish'),
    ('host-owner','node[6:64]','bytes(6)+node[12:64]','owner'),
    ('host-verify','copy == entries','True','verify'),
]


def oracle(tool, root, case):
    src, target = root/'raw',root/'out'
    data = nested()
    if case=='link':
        data = link_pair(SECTORS//2,1024)
    if case in ('cycle','size','block'):
        data = disk.corrupt(case)
        if case == 'cycle':
            data[513] = 2  # invalid parent, finite even without cycle detection
    if case in ('vector','crc'):
        data = bytearray(wide.seed()[:wide.BANK])
        if case=='vector':
            data[576] ^= 1
            wide.seal(data)
        else:
            data[32] ^= 1
        data += bytes(wide.BANK)
    if case in ('extent','body','free','rank','conflict'):
        data = ad03.snapshot(290,{'a':b'x'},2)
        if case=='extent':
            data[584] += 1
            ad03.seal(data)
        if case=='body':
            data[ad03.META] ^= 1
        other = ad03.snapshot(290,{'a':b'old'},1) if case=='rank' else b''
        if case=='conflict':
            other = ad03.snapshot(290,{'a':b'y'},2)
        data = data.ljust(HALF,b'\0')+other.ljust(HALF,b'\0')
    src.write_bytes(data)
    if case in ('publish','geometry','owner','verify'):
        if case=='publish':
            target.write_bytes(b'keep')
        rc = 0 if case=='owner' else 1
        invoke(tool,'convert',src,target,'--sectors','578' if case=='geometry' else '580',rc=rc)
        require(src.read_bytes()==data,'source')
        if case=='owner':
            require(target.read_bytes()[518:524]==data[518:524],'ownership')
        elif case=='publish':
            require(target.read_bytes()==b'keep','publish')
        else:
            require(not target.exists(),'failure atomicity')
    elif case in ('free','rank'):
        report = invoke(tool,'status',src)
        require(report['generation']==2 and report['free_bytes']==HALF-ad03.META-512,'state')
    else:
        invoke(tool,'status',src,rc=1)


def mutants():
    for label,old,new,case in CASES:
        with tempfile.TemporaryDirectory(dir='build') as folder:
            tool = Path(folder)/'tool.py'
            text = TOOL.read_text()
            require(text.count(old)==1,label)
            if case=='verify':
                text = text.replace('temp.flush()', 'temp.flush()\n        entries = {}')
            for broken in (True,False):
                tool.write_text(text.replace(old,new) if broken else text)
                with tempfile.TemporaryDirectory(dir=folder) as root:
                    result = sp.run([sys.executable,'-B',__file__,'probe',tool,root,case],
                                    capture_output=True,timeout=12,text=True)
                    require(result.returncode==int(broken) and result.stdout.strip()==('FAIL' if broken else 'OK'),
                            (label,broken,result.stdout,result.stderr))
            print(label+' | '+case+' | 1 -> 0')


if __name__=='__main__':
    if sys.argv[1]=='link-pair':
        with Path(sys.argv[2]).open('rb') as template, Path(sys.argv[3]).open('xb') as image:
            image.write(template.read(1048576))
            image.write(link_pair(15360,1024))
        sys.exit(0)
    if sys.argv[1]=='probe':
        try:
            oracle(Path(sys.argv[2]),Path(sys.argv[3]),sys.argv[4])
        except apps.Mismatch:
            print('FAIL')
            sys.exit(1)
        print('OK')
    else:
        signal.signal(signal.SIGALRM,apps.timeout)
        with tempfile.TemporaryDirectory(dir='build') as tmp:
            exercise(Path(tmp),sys.argv[1])
        mutants()
