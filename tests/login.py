"""Boot disposable, unclaimed images. Never accept a real password or disk."""
from contextlib import contextmanager
from pathlib import Path
import ctypes as ct
import json
import os
import re
import secrets
import select
import shutil
import socket
import struct
import subprocess as sp
import sys
import tempfile
import time
import zlib

BOOT = Path("build/avis-login.img")
FAULT = b"APP FAULT"
PROMPT = b"avis> "
LOGIN = b"Login: "
PASS = b"Password: "
SETUP = b"Yeni kullanici: "
ACCOUNT = secrets.token_hex(12).encode()
WIFI = secrets.token_hex(9).encode() + b'",;:\\'
SSID = b'Avis Lab; A,B:"\\'
NAME = b"aysu"


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


class Guest:
    def __init__(self, p, qmp, folder):
        self.p, self.qmp, self.folder = p, qmp, folder
        self.read = bytearray()
        self.serial = bytearray()
        greeting = qmp.readline()
        require(greeting and "QMP" in json.loads(greeting), "no QMP")
        self.command("qmp_capabilities")

    def command(self, name, **arguments):
        self.qmp.write(json.dumps({"execute": name, "arguments": arguments}).encode()+b"\n")
        self.qmp.flush()
        while True:
            obj = json.loads(self.qmp.readline())
            require("error" not in obj, "QMP " + name)
            if "return" in obj:
                return obj["return"]

    def wait(self, term, timeout=6):
        stop = time.monotonic() + timeout
        while term not in self.read:
            require(time.monotonic() < stop, "timeout waiting for "+repr(term[:30]))
            if select.select([self.p.stdout], [], [], .1)[0]:
                chunk = os.read(self.p.stdout.fileno(), 16384)
                # A fault can straddle reads, even across two different prompts.
                start = max(0, len(self.serial) - len(FAULT) + 1)
                self.serial += chunk
                require(chunk, "guest stopped")
                pos = self.serial.find(FAULT, start)
                if pos >= 0:
                    # Preserve the numeric reason only. Never log user input.
                    # An incomplete line is still an unconditional failure.
                    while len(self.serial) - pos < 24 and b"\n" not in self.serial[pos:]:
                        if not select.select([self.p.stdout], [], [], .05)[0]:
                            break
                        more = os.read(self.p.stdout.fileno(), 24)
                        if not more:
                            break
                        self.serial += more
                    match = re.match(rb"APP FAULT ([0-9]+) ", self.serial[pos:])
                    raise RuntimeError("guest stopped" + (f" (APP FAULT {int(match[1])})" if match else ""))
                self.read += chunk
        end = self.read.index(term)+len(term)
        reply = bytes(self.read[:end])
        del self.read[:end]
        return reply

    def send(self, raw):
        self.p.stdin.write(raw)
        self.p.stdin.flush()

    def line(self, raw, term=PROMPT, timeout=6):
        self.send(raw+b"\n")
        return self.wait(term, timeout)

    def vga(self):
        path = self.folder / "vga"
        self.command("pmemsave", val=0xb8000, size=10720, filename=str(path.absolute()))
        return path.read_bytes()

    def capture(self, condition):
        start = time.monotonic()
        while time.monotonic()-start < 3:
            page = self.vga()
            if condition(page):
                return page
            time.sleep(.04)
        raise RuntimeError("VGA mismatch")

    def auth(self, name=NAME, password=ACCOUNT, term=PROMPT):
        self.line(name, PASS)
        return self.line(password, term)

    def wifi(self, cmd, term=PROMPT, password=ACCOUNT):
        self.line(b"wifi "+cmd, PASS)
        return self.line(password, term)

    def check_qr(self, name, password):
        self.capture(lambda data: data.count(b"\x20\x70") > 1000 and data.count(b"\x20\x00") > 100)
        path = self.folder / "display.ppm"
        self.command("screendump", filename=str(path.absolute()))
        raw = sp.run(["zbarimg", "--quiet", "--raw", str(path)], capture_output=True,timeout=5)
        def escaped(s):
            return b"".join((b"\\" if x in b'\\;,":' else b"")+bytes([x]) for x in s)
        expected = b"WIFI:T:WPA;S:"+escaped(name)+b";P:"+escaped(password)+b";;\n"
        require(raw.returncode == 0 and raw.stdout == expected, "QR decode from VGA")

    def stop(self):
        self.line(b"exit", b" OK\n")
        require(b"APP EXIT 0 REAP " in self.serial, "abnormal exit")
        require(ACCOUNT not in self.serial and b"APP FAULT" not in self.serial, "serial leak or fault")


@contextmanager
def boot(qemu, image, network="none", *, volume=None, cpus=1):
    with tempfile.TemporaryDirectory(dir="build") as folder:
        folder = Path(folder)
        # Keep the Unix socket name short even in a deeply nested checkout.
        path = os.path.relpath(folder / "qmp")
        cmd = [qemu, "-machine", "pc-i440fx-11.1,accel=tcg", "-cpu", "qemu64,+rdrand,+smep,+smap",
               "-m","128M","-smp",str(cpus),"-nodefaults","-display","none","-no-reboot",
               *(network if isinstance(network, list) else ["-nic",network]),
               "-vga","std","-serial","stdio","-qmp",f"unix:{path},server=on,wait=on"]
        if volume is None:
            cmd += ["-boot","c","-drive",f"if=ide,index=0,format=raw,file={image}"]
        else:
            cmd += ["-kernel","avis-kernel","-initrd",f"{volume},build/avis-sh",
                    "-append","avis-run console fs ."]
        with sp.Popen(cmd,stdin=sp.PIPE,stdout=sp.PIPE,stderr=sp.PIPE) as p:
            try:
                with socket.socket(socket.AF_UNIX) as conn:
                    conn.settimeout(6)
                    for _ in range(300):
                        try:
                            conn.connect(str(path))
                            break
                        except (FileNotFoundError, ConnectionRefusedError):
                            time.sleep(.01)
                        if p.poll() is not None:
                            raise RuntimeError(f"QEMU exited before QMP ({p.returncode})")
                    else:
                        raise RuntimeError("QMP socket unavailable")
                    with conn.makefile("rwb") as io:
                        vm = Guest(p, io, folder)
                        yield vm
                        vm.command("quit")
                        p.wait(timeout=3)
            finally:
                if p.poll() is None:
                    p.kill()
                    p.wait()


def record(image):
    raw = image.read_bytes()
    require(ACCOUNT not in raw and WIFI not in raw and SSID not in raw, "plaintext in image")
    bank = max((1048576, 1048576+15360*512), key=lambda at: struct.unpack_from("<Q",raw,at+24)[0])
    entry = bank+4*512
    require(raw[entry+16:entry+29] == b".avis-account", "unexpected account entry")
    size, sector = struct.unpack_from("<QQ",raw,entry+64)
    require(size == 896 and 33 <= sector < 15360, "invalid record")
    pos = bank+sector*512
    return bank, pos, raw[pos:pos+size]


def independent_check(data, saved):
    # Independent interoperability check, with test-only random inputs.
    argon = ct.CDLL("libargon2.so.1")
    sodium = ct.CDLL("libsodium.so")
    require(sodium.sodium_init() >= 0, "sodium init")
    key = ct.create_string_buffer(32)
    require(argon.argon2id_hash_raw(3,12288,1,ACCOUNT,ct.c_size_t(len(ACCOUNT)),data[40:56],
            ct.c_size_t(16),key,ct.c_size_t(32)) == 0, "Argon2id")
    plain = ct.create_string_buffer(800)
    require(sodium.crypto_aead_xchacha20poly1305_ietf_decrypt_detached(
            plain,None,data[96:],ct.c_ulonglong(800),data[80:96],data[:56],ct.c_ulonglong(56),
            data[56:80],key) == 0, "independent AEAD")
    require((WIFI in plain.raw) == saved, "decrypted profile")


def corrupt(image, bad):
    # Keep both AD03 checksums valid, but alter the authenticator.
    bank, at, _ = record(image)
    data = bytearray(image.read_bytes())
    data[at+80] ^= 1
    struct.pack_into("<I",data,bank+4*512+80,zlib.crc32(data[at:at+1024]))
    meta = data[bank:bank+33*512]
    struct.pack_into("<I",data,bank+32,zlib.crc32(meta[:32]+meta[36:]))
    bad.write_bytes(data)


def exercise(qemu, folder):
    image = folder / "test.img"
    shutil.copyfile(BOOT,image)
    with boot(qemu,image) as vm:
        vm.wait(SETUP)
        vm.line(b"1invalid",SETUP)
        vm.line(NAME,b"Yeni parola: ")
        vm.line(b"short",SETUP)
        vm.line(NAME,b"Yeni parola: ")
        vm.line(ACCOUNT,b"Parola tekrar: ")
        vm.line(ACCOUNT+b"?",SETUP)
        vm.line(NAME,b"Yeni parola: ")
        vm.line(ACCOUNT,b"Parola tekrar: ")
        vm.line(ACCOUNT,LOGIN)
        vm.auth(b"other",ACCOUNT,LOGIN)
        vm.auth(NAME,ACCOUNT+b"!",LOGIN)
        vm.auth(NAME,ACCOUNT+b"\t",LOGIN)
        vm.auth(NAME,b"",LOGIN)
        for key in (*NAME.decode(), "ret"):
            vm.command("human-monitor-command", **{"command-line": "sendkey "+key+" 20"})
            time.sleep(.08)
        vm.wait(PASS)
        vm.send(ACCOUNT)
        time.sleep(.1)
        require(ACCOUNT not in vm.vga()[::2], "password on VGA")
        vm.send(b"Z\x7f\r\n")
        vm.wait(PROMPT)
        require(vm.serial.count(PROMPT) == 1, "premature shell")
        require(b"\naysu\n" in vm.line(b"whoami"), "account name")
        require(b"uid=1000 gid=1000 pid=1" in vm.line(b"id"), "account uid")
        require(b"Cikis 42" in vm.line(b"run /selam 42"), "child after unlock")
        require(b"Hata 13" in vm.line(b"rm //./.avis-account"), "reserved name")
        vm.line(b"logout",LOGIN)
        vm.auth()
        require(b"Radyo surucusu yok" in vm.line(b"wifi"), "radio status")
        require(b"Kayitli ag yok" in vm.wifi(b"list"), "initial list")
        require(b"Giris basarisiz" in vm.wifi(b"add",password=ACCOUNT+b"x"), "wifi reauthentication")
        vm.wifi(b"add",b"Ag adi: ")
        vm.line(SSID,b"Ag parolasi: ")
        require(b"Ag kaydedildi" in vm.line(WIFI), "save wifi")
        require(SSID in vm.wifi(b"list"), "profile list")
        vm.stop()
        require(WIFI not in vm.serial, "wifi echoed")
    require(b"AVSET01"+bytes(889) not in image.read_bytes(), "unclaimed fallback bank")
    first = record(image)[2]
    independent_check(first, True)
    print("Enrolment, rejected input, authentication, shell, logout and encrypted storage OK", flush=True)

    with boot(qemu,image) as vm:
        vm.wait(LOGIN)
        vm.auth()
        vm.wifi(b"qr 1",b"kapanir.\n")
        vm.check_qr(SSID,WIFI)
        require(b"Gizlendi." in vm.line(b""), "manual hide")
        require(vm.vga()[4000:] == b" \x07"*3360, "QR residue")
        vm.wifi(b"show 1",b"kapanir.\n")
        vm.capture(lambda data: WIFI in data[::2])
        require(b"Gizlendi." in vm.wait(PROMPT,20), "timeout")
        require(WIFI not in vm.vga()[::2] and WIFI not in vm.serial, "password residue")
        vm.wifi(b"qr 1 tty",b"\x1b[?25l")
        vm.check_qr(SSID,WIFI)
        require(b"\x1b[?1049l" in vm.line(b""), "serial cleanup")
        vm.wifi(b"show 1 tty",b"\x1b[?25l")
        require(WIFI in vm.line(b""), "explicit serial display")
        vm.wifi(b"add",b"Ag adi: ")
        vm.line(b";"*32,b"Ag parolasi: ")
        vm.line(b","*63)
        vm.wifi(b"qr 2",b"kapanir.\n")
        vm.check_qr(b";"*32,b","*63)
        vm.line(b"")
        require(b"Kayit silindi" in vm.wifi(b"forget 1"), "forget")
        require(b"Kayit bulunamadi" in vm.wifi(b"show 1"), "no display for missing profile")
        vm.stop()
    second = record(image)[2]
    require(first[56:80] != second[56:80], "nonce reuse")
    independent_check(second, False)
    print("Reboot, VGA QR decode (escaped and maximum fields), hiding and encrypted updates OK",flush=True)
    bad = folder / "bad.img"
    corrupt(image,bad)
    with boot(qemu,bad) as vm:
        vm.wait(LOGIN)
        vm.auth(NAME,ACCOUNT,LOGIN)
        require(PROMPT not in vm.serial and SETUP not in vm.serial, "corrupt account accepted")
        vm.send(b"\x04")
        vm.wait(b"APP EXIT 1 REAP ")
    print("Damaged account rejected without re-enrolment OK")


def external(qemu, goose, folder):
    image = folder / "cli.img"
    shutil.copyfile("build/avis-login-busybox.img", image)
    with boot(qemu, image, "user,model=virtio-net-pci,restrict=on") as vm:
        vm.wait(SETUP)
        devices = [d for bus in vm.command("query-pci") for d in bus["devices"]]
        require(any(d["id"]["vendor"] == 0x1af4 and d["class_info"]["class"] == 0x0200
                    for d in devices), "missing Ethernet controller")
        require(not any(d["class_info"]["class"] == 0x0280 for d in devices), "unexpected radio")
        vm.line(NAME,b"Yeni parola: ")
        vm.line(ACCOUNT,b"Parola tekrar: ")
        vm.line(ACCOUNT,LOGIN)
        vm.auth()
        require(b"Radyo surucusu yok" in vm.line(b"wifi"), "Ethernet reported as Wi-Fi")
        require(b"Cikis 126" in vm.line(b"/busybox echo x"), "nonexecutable import")
        vm.line(b"chmod 700 /busybox")
        cases = ((b"echo standalone", b"standalone"), (b"uname -s", b"Avis"),
                 (b"printf %s prova", b"prova"), (b"id", b"uid=1000 gid=1000"),
                 (b"wc -c /oku", b"67 /oku"), (b"cat /oku", b"Avis | help"),
                 (b"stty size", b"25 80"))
        for command, result in cases:
            reply = vm.line(b"/busybox "+command)
            require(b"\n"+result+b"\n" in reply and b"Cikis 0" in reply, "CLI "+command.decode())
        require(b"Cikis 1" in vm.line(b"run /busybox cat"), "ordinary child took stdin")
        vm.line(b"tty /busybox cat",b"cat\n")
        vm.send(b"Satir 1\n")
        vm.wait(b"Satir 1\n")
        vm.wait(b"Satir 1\n")
        vm.send(b"\x04")
        require(b"Cikis 0" in vm.wait(PROMPT), "foreground cat EOF")
        vm.stop()
    print("Unmodified Debian BusyBox, 7 commands, foreground input, EOF and restricted stdin OK")
    print("Guest PCI check: VirtIO Ethernet only. Wi-Fi association and signal unavailable.")
    restored = folder / "restored.img"
    def recover(template):
        sp.run([goose,"run","-g","tools/rescue.goose","--",str(image),str(template),str(restored)],
               check=True,stdout=sp.PIPE,timeout=20)
    recover("build/avis-system.img")
    require(not restored.exists(), "login removed during recovery")
    recover(BOOT)
    require(record(restored)[2] == record(image)[2], "account lost during recovery")
    with boot(qemu, restored) as vm:
        vm.wait(LOGIN)
        vm.auth()
        require(b"Cikis 0" in vm.line(b"/busybox echo restored"), "CLI lost during recovery")
        vm.stop()
    print("Recovery rejects ordinary template and keeps login and external CLI OK")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir="build") as tmp:
        external(sys.argv[1],sys.argv[2],Path(tmp))
        exercise(sys.argv[1],Path(tmp))
