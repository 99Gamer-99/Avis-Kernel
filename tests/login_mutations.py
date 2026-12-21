"""One fault at a time in a private tree. All credentials are ephemeral."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import login as t

qemu, goose = sys.argv[1:]
cases = [
    ("echo", "src/terminal.goose", "if echo { serial_write(ch as u8); }", "if true { serial_write(ch as u8); }"),
    ("name", "user/login.goose", "if result == 0 && n > 0 && same(name", "if result == 0 && n > 0 && !same(name"),
    ("escape", "user/wifi.goose", "ch == 92 || ch == 59 ||", "ch == 92 ||"),
]


def probe(root, label):
    subprocess.run(["make", "-s", "--no-print-directory", "login-image",
                    "GOOSE="+str(Path(goose).resolve())], cwd=root, check=True, timeout=90)
    image = root / "sample.img"
    shutil.copyfile(root / t.BOOT, image)
    with t.boot(qemu,image) as vm:
        vm.wait(t.SETUP)
        vm.line(t.NAME,b"Yeni parola: ")
        vm.line(t.ACCOUNT,b"Parola tekrar: ")
        if label == "echo":
            return int(t.ACCOUNT in vm.serial)
        vm.line(t.ACCOUNT,t.LOGIN)
        if label == "name":
            vm.line(t.NAME,t.PASS)
            vm.send(t.ACCOUNT+b"\n")
            vm.wait(b"\n")
            # Both paths print an ASCII line before the next prompt.
            reply = vm.wait(b"\n")
            t.require(b"Giris basarisiz." in reply or b"Avis | help" in reply, "missing result")
            return int(b"Giris basarisiz." in reply)
        vm.auth()
        vm.wifi(b"add",b"Ag adi: ")
        vm.line(t.SSID,b"Ag parolasi: ")
        vm.line(t.WIFI)
        vm.wifi(b"qr 1",b"kapanir.\n")
        try:
            vm.check_qr(t.SSID,t.WIFI)
        except RuntimeError as e:
            if str(e) == "QR decode from VGA":
                return 1
            raise
        return 0


with tempfile.TemporaryDirectory(dir="build") as folder:
    base = Path(folder)
    for name in ("arch","src","user","tools","tests"):
        shutil.copytree(name,base/name)
    for name in ("Makefile","kernel.goose"):
        shutil.copyfile(name,base/name)
    (base / "build/tty").mkdir(parents=True)
    (base / "build/net").mkdir()
    shutil.copyfile("build/net/curl",base / "build/net/curl")
    for item in Path("build/tty").glob("*.tar.gz"):
        shutil.copyfile(item,base/item)
    for label,filename,old,new in cases:
        source = base / filename
        original = source.read_text()
        t.require(original.count(old) == 1, "mutation anchor "+label)
        source.write_text(original.replace(old,new))
        t.require(probe(base,label) == 1, "undetected fault "+label)
        source.write_text(original)
        t.require(probe(base,label) == 0, "failed restoration "+label)
        print("Login "+label+" | 1 -> 0",flush=True)
