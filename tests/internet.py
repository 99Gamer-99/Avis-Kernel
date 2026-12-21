"""Guest-only curl on a disposable AD03 disk. External requests are opt-in."""
from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
import shutil
import socket
import subprocess
import sys
import tempfile

import login as t
from login import require


def command(vm, text, status=0):
    raw = vm.line(text.encode(), timeout=23)
    print(raw.decode("ascii", "replace").rstrip())
    require(raw.endswith(f"\nCikis {status}\navis> ".encode()), text)
    return raw


def respond(a, b, udp, other):
    with a.accept()[0] as first, b.accept()[0] as second:
        first.settimeout(6)
        second.settimeout(6)
        payload, peer = udp.recvfrom(16)
        require(first.recv(8) == b"A" and second.recv(8) == b"B" and payload == b"C",
                "mixed request payloads")
        # Deliver in reverse order. The guest waits for 'a' first.
        udp.sendto(b"c", peer)
        second.sendall(b"b")
        first.sendall(b"a")
    data, dest = udp.recvfrom(16)
    empty, dest2 = other.recvfrom(16)
    require(data == b"X" and empty == b"" and dest != dest2, "UDP endpoints")
    other.sendto(b"", dest2)
    udp.sendto(b"xyz", dest)


def local(vm):
    command(vm, "run /probe")  # Network right absent.
    with ExitStack() as stack:
        servers = []
        for kind in (socket.SOCK_STREAM, socket.SOCK_STREAM, socket.SOCK_DGRAM,
                     socket.SOCK_DGRAM, socket.SOCK_STREAM):
            host = stack.enter_context(socket.socket(socket.AF_INET, kind))
            host.settimeout(8)
            host.bind(("127.0.0.1", 0))
            servers.append(host)
        for host in servers[:2]:
            host.listen(1)
        # The last bound port deliberately has no TCP listener.
        ports = " ".join(str(s.getsockname()[1]) for s in servers)
        with ThreadPoolExecutor(1) as service:
            result = service.submit(respond, *servers[:4])
            command(vm, "net /probe "+ports)
            result.result(timeout=10)
    print("PASS guest TCP x2 + UDP, UDP x2, empty/truncated datagrams, reordered replies, poll/select, eventfd, "
          "nonblocking I/O, socket options, limits, refusal and /dev/null")


def disk_post(vm):
    # The only POST destination is this loopback fixture. Use a disposable file.
    class Echo(BaseHTTPRequestHandler):
        timeout = 5

        def log_message(self, *args):
            pass

        def do_POST(self):
            if self.headers.get("Content-Length") != "7" or self.rfile.read(7) != b"before\n":
                self.send_error(400)
                return
            self.send_response(200)
            self.send_header("Content-Length", "7")
            self.end_headers()
            self.wfile.write(b"before\n")

    with HTTPServer(("127.0.0.1", 0), Echo) as host, ThreadPoolExecutor(1) as service:
        host.timeout = 8
        url = f"http://10.0.2.2:{host.server_port}/"
        for option in ("", "-o /dev/null "):
            task = service.submit(host.handle_request)
            out = command(vm, "curl -fsS --max-time 6 --data-binary @/marker -w status=%{http_code} "+option+url)
            task.result(timeout=10)
            require(b"status=200" in out and (b"\nbefore\n" in out) == (not option), "POST output")
    print("PASS local HTTP POST from disk, response to stdout and /dev/null")


def external(vm):
    for scheme in ("http", "https"):
        text = ("curl -fsS --max-time 15 -w status=%{http_code},verify=%{ssl_verify_result} "
                +scheme+"://example.com/")
        reply = command(vm, text)
        require(b"<title>Example Domain</title>" in reply and b"status=200,verify=0" in reply,
                "missing public response over "+scheme)
    bad = command(vm, "curl -sS --max-time 15 https://expired.badssl.com/", 60)
    require(b"expired" in bad.split(b"\n", 1)[1] and b"(60)" in bad, "expired certificate")
    print("PASS external DNS, HTTP and verified HTTPS, expired certificate rejected")


def exercise(qemu, goose, mode, nic, image):
    if mode == "local":
        subprocess.run([goose, "run", "-g", "tools/rescue.goose", "--", t.BOOT, t.BOOT,
                        image, "/probe", "build/net-wired"], check=True, timeout=20)
        require(image.exists(), "cannot prepare probe")
    else:
        require(mode == "external", "unknown test")
        shutil.copyfile(t.BOOT, image)
    with t.boot(qemu, image, nic) as vm:
        vm.wait(t.SETUP)
        vm.line(t.NAME, b"Yeni parola: ")
        vm.line(t.ACCOUNT, b"Parola tekrar: ")
        vm.line(t.ACCOUNT, t.LOGIN)
        vm.auth()
        require(b"Hata" not in vm.line(b"write /marker before"), "create marker")
        require(b"nameserver 10.0.2.3\n" in vm.line(b"cat /etc/resolv.conf"), "resolver config")
        require(b"mbedTLS/" in command(vm, "curl --version"), "missing TLS library")
        if mode == "local":
            require(b"Hata" not in vm.line(b"chmod 700 /probe"), "probe chmod")
            local(vm)
            disk_post(vm)
        else:
            external(vm)
        require(b"\nbefore\n" in vm.line(b"cat /marker"), "damaged disk after networking")
        require(b"Hata" not in vm.line(b"append /marker after"), "append marker")
        vm.line(b"logout", t.LOGIN)
        vm.auth()
        vm.stop()
    with t.boot(qemu, image, nic) as vm:
        vm.wait(t.LOGIN)
        vm.auth()
        require(b"\nbefore\nafter\n" in vm.line(b"cat /marker"), "lost disk write on reboot")
        vm.stop()
    print("PASS disk writes before and after network, logout, reboot, login")
    if mode == "local":
        import dynamic
        pie = Path("build/net-wired-pie").read_bytes()
        volume = dynamic.volume(image.with_suffix(".avfs"), "normal", [(0, 5, "probe", pie)])
        with t.boot(qemu, None, nic, volume=volume) as vm:
            vm.wait(t.PROMPT)
            local(vm)
            vm.stop()
        print("PASS dynamically linked glibc network client in AVFS")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir="build") as folder:
        exercise(*sys.argv[1:4], sys.argv[4:], Path(folder)/"guest.img")
