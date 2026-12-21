"""Loopback and QEMU user networking to a test server on 127.0.0.1."""
import hashlib, re
from pathlib import Path
import signal
import socket
import subprocess as sp
import sys
import threading

import apps
from apps import require
import guest
import variants
import security
from tempfile import TemporaryDirectory

SRC='src/localnet.goose'
CASES=[
    ('backlog','p[target+3] == 0 || p[target+10] != 0','p[target+3] == 0',14),
    ('peer-eof','p[endpoint(peer)+11] = 1;','p[endpoint(peer)+11] = 0;',15),
    ('close','handles[a as i64] = Handle { .. };','handles[a as i64] = Handle { .. }; if a >= 3 { return -9; }',1),
    ('raw','if base == 3 { return -1; }','',2),
    ('family','if a != 2 { return -97; }','',3),
    ('in-use','if locate(p,port,kind) >= 0','if false',5),
    ('size','if c > PAYLOAD { return -90; }','if c > PAYLOAD { return -22; }',6),
    ('copy','if !user_span(buf,b,c,false) { return -14; }','if !user_span(buf,b,c,false) { return -22; }',7),
    ('queue','if elf16(p,to+8) != 0','if false',8),
    ('limit','for i in ENDPOINTS {\n        let at = NET+i*SLOT;\n        if p[at] == 0',
     'for i in ENDPOINTS-1 {\n        let at = NET+i*SLOT;\n        if p[at] == 0',10),
]


DEVICE=['-netdev','user,id=lab','-device',
        'virtio-net-pci,disable-modern=on,addr=0x5,mac=52:54:00:12:34:56,'
        'romfile=,netdev=lab,rx_queue_size=256,tx_queue_size=256']


def fetch(qemu,kernel,name,port,fd):
    return guest.run(qemu,kernel,['build/net-'+name]*2,'avis-run net '+port,
                     DEVICE,shift=0,fd=fd)


def udp(qemu):
    with socket.socket(type=socket.SOCK_DGRAM) as sock:
        sock.bind(('127.0.0.1',0))
        sock.settimeout(20)
        port=str(sock.getsockname()[1])
        records=[]
        def serve():
            for i in range(4):
                data,addr=sock.recvfrom(32)
                records.append(data)
                sock.sendto(data,addr)
        server=threading.Thread(target=serve,daemon=True)
        server.start()
        for i in range(2):
            run=sp.run(['build/net-udp',port],capture_output=True,timeout=5)
            require((run.stdout,run.stderr,run.returncode)==(b'Avis UDP\n',b'',0),'UDP Linux')
        out=fetch(qemu,'avis-kernel','udp',port,1)
        require(out==b'APP BEGIN\nAvis UDP\n\nAPP EXIT 0 REAP 248 OK\n'*2,repr(out))
        server.join(3)
        require(records==[b'Avis UDP\n']*4,'UDP replies')
        print('UDP Linux and Avis x2',out)


def http(qemu,kernel):
    payload=bytes(range(256))*4096
    with socket.socket() as listener:
        listener.settimeout(85)
        listener.bind(('127.0.0.1',0))
        listener.listen(2)
        port=str(listener.getsockname()[1])
        requests=[]
        def serve():
            for _ in range(4):
                conn,_=listener.accept()
                with conn:
                    conn.settimeout(60)
                    req=b''
                    while len(req)<35:
                        data=conn.recv(35-len(req))
                        if not data:
                            return
                        req+=data
                    if req!=b'GET / HTTP/1.0\r\nHost: localhost\r\n\r\n':
                        return
                    requests.append(req)
                    conn.sendall(b'HTTP/1.0 200 OK\r\nContent-Length: 1048576\r\n\r\n'+payload)
        server=threading.Thread(target=serve,daemon=True)
        server.start()
        clients=[sp.Popen(['build/net-http',port],stdout=sp.PIPE,stderr=sp.PIPE) for _ in range(2)]
        for client in clients:
            require(client.communicate(timeout=9)==(payload,b'') and client.returncode==0,'HTTP Linux')
        out=fetch(qemu,kernel,'http',port,1)
        require(out==(b'APP BEGIN\n'+payload+b'\nAPP EXIT 0 REAP 248 OK\n')*2,
                repr((len(out),out[:48],out[-80:])))
        server.join(timeout=3)
        require(not server.is_alive() and len(requests)==4,'HTTP server')
    with socket.socket() as closed:
        closed.bind(('127.0.0.1',0))
        port=str(closed.getsockname()[1])
        run=sp.run(['build/net-http',port],capture_output=True,timeout=3)
        require((run.stdout,run.stderr,run.returncode)==(b'',b'hata=111\n',1),'Linux refused')
        out=fetch(qemu,kernel,'http',port,2)
        require(out==b'APP BEGIN\nhata=111\n\nAPP EXIT 1 REAP 248 OK\n'*2,repr(out))
    print('Linux and Avis HTTP 2 x',len(payload),hashlib.sha256(payload).hexdigest(),'closed',out)


def http_delivery(qemu):
    """One Linux request, then two Avis requests. Compare with a separate oracle."""
    import time

    request = b'GET / HTTP/1.0\r\nHost: localhost\r\n\r\n'
    cases = [
        ('empty', b'0', [], 0, True),
        ('fragmented', b'6', [b'1', b'23', b'456'], .01, True),
        ('binary', b'65537', [bytes(range(256))*256, b'!'], 0, True),
        ('truncated', b'25', [b'4/25'], 0, False),
        ('duplicate', b'0\r\nContent-Length: 0', [], 0, False),
        ('overflow', b'18446744073709551616', [], 0, False),
        ('delayed', b'4', [b'Avis'], .25, True),
        ('next', b'2', [b'OK'], 0, True),
    ]
    for label, length, pieces, delay, success in cases:
        head = b'HTTP/1.0 200 OK\r\nContent-Length: '+length+b'\r\n\r\n'
        body = b''.join(pieces)
        expected = (body, b'', 0) if success else (body, b'hata=5\n', 1)
        seen = []

        def serve():
            try:
                for _ in range(3):
                    with listener.accept()[0] as peer:
                        peer.settimeout(4)
                        seen.append(peer.recv(len(request), socket.MSG_WAITALL))
                        peer.sendall(head)
                        for piece in pieces:
                            if delay:
                                time.sleep(delay)
                            peer.sendall(piece)
            except OSError as exc:
                seen.append(str(exc))

        with socket.socket() as listener:
            listener.bind(('127.0.0.1', 0))
            port = str(listener.getsockname()[1])
            listener.settimeout(6)
            listener.listen(3)
            server = threading.Thread(target=serve, daemon=True)
            server.start()
            ref = sp.run(['build/net-http', port], capture_output=True, timeout=5)
            require((ref.stdout, ref.stderr, ref.returncode) == expected, label+' Linux')
            out = fetch(qemu, 'avis-kernel', 'http', port, None)
            server.join(6)
            stdout, stderr, code = expected
            want = b'APP BEGIN\n'+stdout+stderr+b'\nAPP EXIT %d REAP 248 OK\n'%code
            require(out == want*2, repr((label, len(out), out[:80])))
            require(not server.is_alive() and seen == [request]*3, label+' requests')
        print('HTTP', label, 'Linux + Avis x2, exit', code, flush=True)


FRAME_CASES=[
    ('peer-queue','dest.queued < QUEUE','dest.queued <= QUEUE'),
    ('arp-length','length < 42','length < 41'),
    ('arp-source','get_ip(mem,28) != HOST_IP || ',''),
    ('arp-mac','if mem[6+i] != mem[22+i]','if i == 9'),
    ('eth-address','get_ip(rx,0) != 0x52540012 || ',''),
    ('eth-size','n > PACKET','n > PACKET+1'),
    ('ip-length','size+34 > n','size+33 > n'),
    ('ip-checksum','net_sum(rx,14,20,0) != 0','false'),
    ('fragment','(get_be(rx,20) & 0xbfff) != 0','false'),
    ('udp-checksum','net_sum(rx,34,size,pseudo(UDP,size,ip)) != 0','false'),
    ('tcp-checksum','net_sum(rx,34,size,pseudo(TCP,size,ip)) != 0','false'),
    ('tcp-sequence',' && seq == want',' && want >= 0 && seq >= 0'),
    ('tcp-duplicate-syn','(flags & 2) == 0 && seq','flags >= 0 && seq'),
    ('peer-ip','get_ip(rx,26) != ip || ',''),
    ('port-pair',' || get_be(rx,36) != local',' || local == 0'),
]


def frame_trials(goose,qemu):
    # Run parser checks inside a private guest image. An aborted check
    # returns EBADMSG before PCI setup, a passing one must reach real TCP.
    with TemporaryDirectory() as tmp, socket.socket() as closed:
        work=Path(tmp)
        security.copy_sources(work)
        src='src/wire.goose'
        file=work/src
        old='if nic_start() != 0'
        security.edit(work,(src,old,'if !frame_tests(mem,wire_buffer) { return -74; }\n    '+old))
        file.write_text(file.read_text()+Path('tests/frames.goose').read_text())
        original=file.read_bytes()
        closed.bind(('127.0.0.1',0))
        port=str(closed.getsockname()[1])
        kernel=work/'avis-kernel'
        def build():
            sp.run(['make','-s','GOOSE='+goose],cwd=work,timeout=50,check=True)
        build()
        reference=kernel.read_bytes()
        http(qemu,kernel)
        print('QEMU seed 0x41564953, 3 ARP rejects, 110 short, 128 flipped, 10 other, 2 sequence checks, queue 10+1 FIFO')
        for name,a,b in FRAME_CASES:
            security.edit(work,(src,a,b))
            for broken in (True,False):
                if not broken:
                    file.write_bytes(original)
                build()
                if not broken:
                    require(reference==kernel.read_bytes(),'frame build differs')
                run=fetch(qemu,kernel,'http',port,None)
                code=74 if broken else 111
                require(run==b'APP BEGIN\nhata=%d\n\nAPP EXIT 1 REAP 248 OK\n'%code*2,repr((name,run)))
            print(name,'| EBADMSG vs ECONNREFUSED | 1 -> 0',flush=True)


def probe(qemu,kernel):
    out=guest.run(qemu,kernel,['build/net-contract']*2,'avis-run 42',shift=1)
    for i in range(17):
        if out==b'APP BEGIN\n\nAPP EXIT %d REAP 249 OK\n'%i*2:
            return 'step '+str(i) if i else 'OK'
    raise RuntimeError(repr(out))


def double(qemu,kernel):
    with socket.socket() as sock:
        sock.bind(('127.0.0.1',0))
        sock.listen(2)
        sock.settimeout(5)
        seen=[]
        def serve():
            try:
                for _ in range(2):
                    with sock.accept()[0] as a,sock.accept()[0] as b:
                        req=[]
                        for c in (a,b):
                            c.settimeout(5)
                            req.append(c.recv(19,socket.MSG_WAITALL))
                        if req!=[b'GET /%d HTTP/1.0\r\n\r\n'%i for i in range(2)]: return
                        seen.append(req)
                        for c,body in [(b,b'B'),(a,b'A')]:
                            c.sendall(b'HTTP/1.0 200 OK\r\nContent-Length: 1\r\n\r\n'+body)
                            c.shutdown(socket.SHUT_WR)
            except OSError:
                return
        server=threading.Thread(target=serve,daemon=True)
        server.start()
        out=fetch(qemu,kernel,'double',str(sock.getsockname()[1]),None)
        if re.fullmatch(rb'(APP BEGIN\n\nAPP EXIT 3 REAP \d+ OK\n){2}',out): return 'third'
        server.join(6)
        require(len(seen)==2 and re.fullmatch(rb'(APP BEGIN\nAB\n\nAPP EXIT 0 REAP \d+ OK\n){2}',out),repr((seen,out)))
        return 'OK'

def test(goose,qemu):
    require(double(qemu,'avis-kernel')=='OK','double')
    print('two simultaneous HTTP requests, both received before reverse replies, third EBUSY x2',flush=True)
    variants.run(goose,qemu,__file__,[('third','src/wire.goose','!= 0 { return -16; }','!= 0 { return -11; }','third')])
    udp(qemu)
    http(qemu,'avis-kernel')
    http_delivery(qemu)
    frame_trials(goose,qemu)
    for name in ('net-echo','net-contract','net-pair'):
        exe=Path('build')/name
        observed=guest.run(qemu,'avis-kernel',[exe]*2,'avis-run',shift=3 if name=='net-echo' else 1,fd=1)
        expected=b''
        for _ in range(2):
            linux=sp.run([exe],capture_output=True,timeout=6)
            require(not linux.stderr and linux.returncode==0,'Linux '+name)
            frames={'net-echo':253,'net-pair':248,'net-contract':249}[name]
            expected+=b'APP BEGIN\n'+linux.stdout+b'\nAPP EXIT 0 REAP %d OK\n'%frames
        require(observed==expected,repr(observed))
        print(name,'Linux and Avis',observed)
    require(probe(qemu,'avis-kernel')=='OK','limits')
    out=guest.run(qemu,'avis-kernel',['build/net-http']*2,'avis-run 42',shift=3,fd=2)
    require(out==b'APP BEGIN\nhata=111\n\nAPP EXIT 1 REAP 248 OK\n'*2,repr(out))
    print('100 sockets, 50 loopback connections, peer EOF, backlog, all slots reusable x2')
    print('Avis closed local port 42',out)
    variants.run(goose,qemu,__file__,[(k,SRC,a,b,'step '+str(i)) for k,a,b,i in CASES])


if __name__=='__main__':
    signal.signal(signal.SIGALRM,apps.timeout)
    if sys.argv[1]=='probe':
        result=(double if sys.argv[4]=='third' else probe)(*sys.argv[2:4])
        print(result)
        sys.exit(int(result!='OK'))
    test(*sys.argv[1:])
