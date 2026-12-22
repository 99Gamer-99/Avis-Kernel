"""Synchronized, disposable TCG guests contending for one host logical CPU."""
from concurrent.futures import ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Barrier
import os
import re
import shutil
import sys
import time

import login as t


def http_check(vm):
    # No DNS or outside network. Read a fresh response after a short server delay.
    class Reply(BaseHTTPRequestHandler):
        timeout = 4

        def log_message(self, *args):
            pass

        def do_GET(self):
            if self.path != "/check":
                self.send_error(404)
                return
            time.sleep(.25)
            self.send_response(200)
            self.send_header("Content-Length", "6")
            self.end_headers()
            self.wfile.write(b"alive\n")

    with HTTPServer(("127.0.0.1", 0), Reply) as server, ThreadPoolExecutor(1) as worker:
        server.timeout = 5
        task = worker.submit(server.handle_request)
        reply = vm.line(f"curl -fsS --max-time 4 http://10.0.2.2:{server.server_port}/check".encode())
        task.result(timeout=6)
        status = re.search(rb"\nCikis ([0-9]+)\n", reply)
        if not reply.endswith(b"\nalive\n\nCikis 0\navis> "):
            code = int(status[1]) if status else "missing"
            raise RuntimeError(f"HTTP body mismatch or curl exit={code}")


def exercise(qemu, nic, image, start, cpu, cpus):
    # Pin this worker before Popen. QEMU and its threads inherit the affinity.
    os.sched_setaffinity(0, {cpu})
    shutil.copyfile(t.BOOT, image)
    stage = "boot"
    try:
        with t.boot(qemu, image, nic, cpus=cpus) as vm:
            t.require(os.sched_getaffinity(vm.p.pid) == {cpu}, "affinity")
            t.require(len(vm.command("query-cpus-fast")) == cpus, "vCPU count")
            boot_start = time.monotonic()
            vm.wait(t.SETUP)
            boot_ms = round((time.monotonic() - boot_start) * 1000)
            stage = "username"
            vm.line(t.NAME, b"Yeni parola: ")
            stage = "first password"
            vm.line(t.ACCOUNT, b"Parola tekrar: ")
            stage = "barrier"
            start.wait(timeout=10)
            stage = "enroll"
            then = time.monotonic()
            vm.line(t.ACCOUNT, t.LOGIN)
            elapsed = time.monotonic() - then
            stage = "authenticate"
            vm.auth(t.NAME, t.ACCOUNT+b"!", t.LOGIN)
            t.require(t.PROMPT not in vm.serial, "rejected login opened shell")
            vm.auth()
            stage = "command"
            reply = vm.line(b"curl --version")
            t.require(b"mbedTLS/" in reply and b"Cikis 0" in reply, "curl after setup")
            if nic != "none":
                stage = "local HTTP"
                http_check(vm)
            stage = "disk write"
            t.require(b"Hata" not in vm.line(b"write /check persisted"), "disk write")
            vm.stop()
        stage = "account record"
        t.record(image)
        stage = "reboot"
        with t.boot(qemu, image, nic, cpus=cpus) as vm:
            t.require(len(vm.command("query-cpus-fast")) == cpus, "reboot vCPU count")
            vm.wait(t.LOGIN)
            stage = "second login"
            vm.auth()
            stage = "disk read"
            t.require(b"\npersisted\n" in vm.line(b"cat /check"), "disk read")
            vm.stop()
    except Exception as exc:
        start.abort()
        raise RuntimeError(f"{stage}: {exc}") from exc
    return boot_ms, round(elapsed * 1000)


def run(qemu, nic, guests=2, rounds=3, cpus=1):
    cpu = max(os.sched_getaffinity(0))
    print(f"Load: {guests} guests x {cpus} vCPU on host CPU {cpu}, {rounds} rounds", flush=True)
    failures = 0
    with ThreadPoolExecutor(guests) as pool:
        for i in range(rounds):
            start = Barrier(guests)
            with TemporaryDirectory(dir="build") as tmp:
                tasks = [pool.submit(exercise, qemu, nic, Path(tmp)/f"{j}.img", start, cpu, cpus)
                         for j in range(guests)]
                for j, task in enumerate(tasks):
                    try:
                        boot_ms, value = task.result()
                    except Exception as exc:
                        failures += 1
                        print(f"round {i+1} guest {j+1} FAIL {exc!r}", flush=True)
                    else:
                        print(f"round {i+1} guest {j+1} OK boot_ms={boot_ms} enroll_ms={value}", flush=True)
    t.require(not failures, f"{failures}/{guests*rounds} load checks failed")
    print(f"PASS {guests*rounds} enrollments on host CPU {cpu}, login, curl, disk, reboot")


if __name__ == "__main__":
    cpus = int(sys.argv[2])
    t.require(cpus in (1, 2), "invalid vCPU count")
    errors = []
    for guests, rounds in ((2, 3), (3, 1)):
        try:
            run(sys.argv[1], sys.argv[3:], guests, rounds, cpus)
        except RuntimeError as failure:
            errors.append(f"{guests} guests: {failure}")
    t.require(not errors, ", ".join(errors))
