"""Exercise active TCP open on a private Ethernet link. No outside traffic."""
from pathlib import Path
from struct import pack, unpack
from tempfile import TemporaryDirectory
from time import monotonic
import shutil
import socket
import sys

import login
import network
from login import require

GUEST = bytes.fromhex("525400123456")
ROUTER = bytes.fromhex("525400123402")
SRC = socket.inet_aton("10.0.2.15")
DST = socket.inet_aton("10.0.2.2")


def checksum(data):
    data += bytes(len(data) % 2)
    total = sum(unpack(f"!{len(data)//2}H", data))
    while total >> 16:
        total = (total & 65535) + (total >> 16)
    return pack("!H", total ^ 65535)


def reply(port, flags, ack, body=b""):
    size = 20 + len(body)
    header = pack("!BBHHHBB", 69, 0, size + 20, 1, 0x4000, 64, 6)
    ip = header + checksum(header + DST + SRC) + DST + SRC
    tcp = pack("!HHIIBBH", 8080, port, 12 if flags == 18 else 13, ack % 2**32, 80, flags, 4096)
    check = checksum(DST + SRC + pack("!HH", 6, size) + tcp + bytes(4) + body)
    return GUEST + ROUTER + b"\x08\x00" + ip + tcp + check + bytes(2) + body


def serve(link, peer, mode):
    first = None
    resolved = False
    attempts = 0
    stop = monotonic() + 17
    while monotonic() < stop:
        frame, addr = link.recvfrom(2048)
        require(addr == peer and frame[6:12] == GUEST, "unexpected peer")
        if frame[12:14] == b"\x08\x06":
            require(frame[38:42] == DST, "ARP address")
            resolved = True
            arp = bytes.fromhex("08060001080006040002") + ROUTER + DST + GUEST + SRC
            link.sendto(GUEST + ROUTER + arp + bytes(18), peer)
            continue
        require(frame[26:34] == SRC + DST and frame[23] == 6, "expected local TCP")
        port, dest, seq, ack = unpack("!HHII", frame[34:46])
        require(dest == 8080, "wrong port")
        # NIC reset and ARP delimit each invocation. A retransmission from
        # the expired command can be in flight before the new invocation.
        if not resolved:
            continue
        if frame[47] == 2:
            if mode == "silent":
                return
            if not attempts:
                first = port, seq, monotonic()
            require((port, seq) == first[:2], "SYN changed sequence or port")
            attempts += 1
            if mode == "delayed" and attempts < 4:
                continue
            delay = monotonic() - first[2]
            if mode == "delayed":
                require(delay >= 5, f"premature final retry at {delay:.2f}s")
            link.sendto(reply(port, 18, seq + 1), peer)
        elif frame[47] & 8:
            request = frame[34 + (frame[46] >> 4)*4:]
            require(ack == 13 and request.startswith(b"GET / HTTP/1.1"), "bad request")
            body = b"HTTP/1.0 200 OK\r\nContent-Length: 5\r\n\r\nalive"
            link.sendto(reply(port, 25, seq + len(request), body), peer)
            return
    raise TimeoutError(mode)


def exercise(vm, link, peer):
    for mode in ("delayed", "silent", "fresh"):
        # With <1s left curl can refuse before socket creation (SIGALRM).
        # Require an actual unanswered SYN and a deadline below the next retry.
        limit = 2 if mode == "silent" else 15
        before = monotonic()
        vm.send(f"curl -fsS --max-time {limit} http://10.0.2.2:8080/\n".encode())
        try:
            serve(link, peer, mode)
        except TimeoutError:
            print(mode, vm.wait(login.PROMPT, 15))
            raise
        result = vm.wait(login.PROMPT, 19)
        elapsed = monotonic() - before
        if mode == "silent":
            require(b"Cikis 28\n" in result and 1.8 <= elapsed < 4, f"deadline {elapsed:.2f} {result!r}")
        else:
            require(b"\nalive\nCikis 0\n" in result, repr(result))
        print(f"{mode}: {elapsed:.2f}s OK")


with TemporaryDirectory(dir="build") as tmp, socket.socket(type=socket.SOCK_DGRAM) as sock:
    sock.bind(("127.0.0.1", 0))
    sock.settimeout(6)
    with socket.socket(type=socket.SOCK_DGRAM) as reservation:
        reservation.bind(("127.0.0.1", 0))
        peer = reservation.getsockname()
    nic = network.DEVICE.copy()
    nic[1] = f"socket,id=lab,udp=127.0.0.1:{sock.getsockname()[1]},localaddr=127.0.0.1:{peer[1]}"
    image = Path(tmp) / "check.img"
    shutil.copyfile(login.BOOT, image)
    with login.boot(sys.argv[1], image, nic, cpus=int(sys.argv[2])) as machine:
        machine.wait(login.SETUP)
        machine.line(login.NAME, b"Yeni parola: ")
        machine.line(login.ACCOUNT, b"Parola tekrar: ")
        machine.line(login.ACCOUNT, login.LOGIN)
        machine.auth()
        exercise(machine, sock, peer)
        machine.stop()
