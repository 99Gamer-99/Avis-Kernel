"""Single static glibc reference. Only this locally built image runs natively."""
import hashlib
import os
import re
import signal
import struct
import subprocess as sp
import sys
from pathlib import Path

import apps
from apps import BUILD, HELLO, NX, PAGE, STACK, require

LIBC = BUILD / "hello-libc"
LINUX = [12, 12, 158, 218, 273, 334, 318, 302, 318, 267, 12, 12, 12, 10, 5, 1, 231]
AVIS = LINUX[:-2] + [16, 1, 231]  # fstat exposes a character device, ioctl is unsupported.
BASELINE = set("""movaps movd movdqa movdqu movhps movq movups pand pcmpeqb pcmpeqd
                  pmovmskb pshufd pshuflw psubb punpcklbw punpckldq punpcklqdq
                  punpcklwd pxor""".split())


def linux_trace(args):
    output = sp.check_output(["gdb", "-nx", "-q", "-batch", "-x", "tests/linux.gdb",
                              "--args", str(LIBC), *args], env=dict(os.environ, DEBUGINFOD_URLS="",
                              LC_ALL="C"), text=True, timeout=15)
    rows = [[int(v, 0) for v in line.split()] for line in re.findall("^TRACE (.+)$", output, re.M)]
    # catch syscall reports entry and return, except for exit_group.
    require(len(rows) == len(LINUX)*2-1 and [r[0] for r in rows[::2]] == LINUX,
            "Linux trace changed, review syscall scope")
    for i, row in enumerate(rows[::2]):
        if row[0] == 231:
            require(row[1] == (42 if args else 0), "Linux exit_group")
            result = "exit"
        else:
            after = rows[2*i+1]
            require(after[0] == row[0], "unpaired syscall")
            result = after[-1]
        print("Linux trace", *row[:-1], "=>", result)


def vectors(trace):
    # Filter out firmware and the kernel. Static glibc also ships unselected
    # multi-version implementations, so inspect the blocks translated by TCG.
    seen = set()
    for line in trace.read_text().splitlines():
        match = re.match(r"^0x([0-9a-f]+):\s+(?:[0-9a-f]{2} +)+(\w+)", line)
        if not match or not 0x400000 <= int(match[1], 16) < 0x3fe00000:
            continue
        op = match[2]
        require(not op.startswith("v") and not re.search(r"%[yz]mm", line), "AVX block")
        if "%xmm" in line:
            require(op in BASELINE, "unexpected vector instruction "+op)
            seen.add(op)
    require(seen, "no translated SSE blocks")
    print("Guest SIMD | SSE2 ceiling |", *sorted(seen))


def rows(output, key):
    return [tuple(int(v, 16) for v in line.split())
            for line in re.findall("^"+key+" (.+)$", output, re.M)]


def word(image, pos):
    return struct.unpack_from("<Q", image, pos)[0]


class Reference:
    """Snapshot the whole host alias while stopped, before mutation and before unmap."""

    def __init__(self, status):
        self.status = status
        self.data = LIBC.read_bytes()
        self.pages = apps.expected_pages(self.data, status == 42, LIBC.name)
        self.count = apps.frame_count(self.pages)
        self.heap = max(va for va in self.pages if va < 0x3fe00000) + PAGE
        headers = apps.header(self.data)[2]
        self.tls, = [p for p in headers if p[0] == 7]
        relro, = [p for p in headers if p[0] == 0x6474e552]
        self.ro = relro[3] & -PAGE
        self.end = (relro[3]+relro[6]) & -PAGE
        require(0 < self.end-self.ro and self.count <= 278, "reference layout")

    def entry(self, work, sym):
        return rf'''set $slot = $slot + 1
eval "dump binary memory {work}/start%d 0x200000 0x%x", $slot, 0x200000+$live*4096'''

    def release(self, work, sym):
        # Goose stores clear_tid and robust_head immediately before owned.
        # Verify both registrations while still live in the release hook.
        return rf'''printf "STATE %lx %lx %lx %lx\n", $live, ((unsigned long*)$owned)[-2], ((unsigned long*)$owned)[-1], $fs_base
eval "dump binary memory {work}/pfns%d 0x%lx 0x%lx", $slot, $owned, $owned+$live
eval "dump binary memory {work}/end%d 0x200000 0x%x", $slot, 0x200000+$live*4096'''

    def __call__(self, work, sym):
        return rf'''set $slot = -1
hbreak *{sym["module_window"]}
commands
silent
if $rsi
  set $first = $rdi
  set $last = $rsi
else
  printf "WINDOW %lx %lx %lx\n", $first, $last, *(unsigned long*){sym["pd"]+144*8}
  eval "dump binary memory {work}/pt%d 0x%x 0x%x", $slot+1, {sym["module_pt"]}, {sym["module_pt"]+PAGE}
end
continue
end
hbreak *{sym["app_window"]}
commands
silent
if $rsi
  set $live = $rsi
  set $owned = (unsigned int*)$rdi
else
  eval "dump binary memory {work}/wipe%d 0x200000 0x%x", $slot, 0x200000+$live*4096
end
continue
end
hbreak *{sym["give_page_g"]}
commands
silent
printf "GIVE %lx %lx %lx\n", $slot, $rdx, $states[$rdx>>12]
continue
end
hbreak *{sym["app_syscall"]}
commands
silent
printf "LIBC %lx %lx %lx %lx %lx %lx %lx %lx %lx %lx\n", $rax,$rdi,$rsi,$rdx,$r10,$r8,$r9,$fs_base,$cr0,$cr4
if $rax == 158
  eval "dump binary memory {work}/tls%d 0x%lx 0x%lx", $slot, $rsi-{self.tls[6]}, $rsi
end
if $rax == 267
  eval "dump binary memory {work}/init%d 0x%lx 0x%lx", $slot, $fs_base-{self.tls[6]}, $fs_base
end
continue
end
'''

    def check(self, work, sym, output, low):
        modules = rows(output, "WINDOW")
        require(len(modules) == 2, "module window count")
        for i, (base, end, directory) in enumerate(modules):
            require(end-base == len(self.data) and end <= 0x400000 and
                    (directory & ~0x20) == sym["module_pt"]+1, "module directory")
            table = struct.unpack("<512Q", (work/f"pt{i}").read_bytes())
            expected = [NX | 1 | a for a in range(base & -PAGE, end, PAGE)]
            require([v & ~0x20 for v in table] == expected+[0]*(512-len(expected)), "module RO/NX")
        vectors(work/"trace")
        calls = rows(output, "LIBC")
        frames = rows(output, "RETURN")
        results = [r[-1] if r[-1] < 2**63 else r[-1]-2**64 for r in frames if r[1] == 256]
        require([c[0] for c in calls] == AVIS*2, "libc call sequence")
        require(len(results) == 2*(len(AVIS)-1), "libc return count")
        require(len(rows(output, "STATE")) == 2, "process state")
        starts = [r for r in frames if r[1] == 0]
        require(len(starts) == 2 and all(r[5] == STACK+PAGE-400 for r in starts), "libc SP")
        for slot, state in enumerate(rows(output, "STATE")):
            group = calls[slot*len(AVIS):(slot+1)*len(AVIS)]
            values = results[slot*(len(AVIS)-1):(slot+1)*(len(AVIS)-1)]
            fs = group[2][2]
            require(all(c[7] == (0 if i <= 2 else fs) for i, c in enumerate(group)), "FS context")
            require(all(not c[8] & 12 and c[9] & 0x40600 == 0x600 for c in group), "SSE controls")
            require(group[2][1] == 0x1002 and self.heap <= fs < group[1][1], "TLS base")
            require(group[13][1:4] == (self.ro, self.end-self.ro, 1), "RELRO request")
            require(group[-2][1] == 1 and group[-2][3] == 8 and group[-1][1] == self.status,
                    "stdout fd, length or exit_group")
            require(values == [self.heap, group[1][1], 0, 1, 0, 0, 16, 0, 8, len("/hello-libc"),
                               group[1][1], group[11][1], group[12][1], 0, 0, -25, 8], "libc results")
            if slot == 0:
                for c, v in zip(group, values+["exit"], strict=True):
                    print("Avis trace", *c[:7], "=>", v)
            live, tid, robust, host_fs = state
            require((tid, robust, host_fs) == (group[3][1], group[4][1], 0), "registration or FS")
            heap_pages = (values[12]-self.heap+PAGE-1)//PAGE
            require(live == self.count+heap_pages and 0 < heap_pages <= 64, "heap charge")
            self.memory(work, slot, sym, live, rows(output, "GIVE"))
        return live

    def memory(self, work, slot, sym, count, given):
        def read(key):
            return (work/f"{key}{slot}").read_bytes()
        _, _, off, _, _, n, m, _ = self.tls
        # libc owns TLS. At SET_FS its block is still empty. By readlinkat
        # the initializer has run and the process may already use .tbss.
        require(read("tls")[n:] == bytes(m-n) and read("init")[:n] == self.data[off:off+n],
                "TLS template or .tbss")
        pfns = [x*PAGE for x in struct.unpack(f"<{count}I", read("pfns"))]
        require(len(set(pfns)) == count and all(0x200000 <= p < 128<<20 and p%PAGE == 0 for p in pfns),
                "heap ownership")
        releases = [(a, state) for i, a, state in given if i == slot]
        expected = [(p, state) for p in pfns for state in (2, 1)]
        require(releases[:len(expected)] == expected, "heap free or second free")
        released_work = releases[len(expected):]
        require(len(released_work) == 208 and len(set(p for p,s in released_work if s==2)) == 208
                and not set(p for p,s in released_work).intersection(pfns), "workspace release")
        start = read("start")
        frames = {p: start[i*PAGE:(i+1)*PAGE] for i, p in enumerate(pfns[:self.count])}
        apps.verify_tables(frames, self.pages, sym)
        end = read("end")
        require(len(end) == PAGE*count and read("wipe") == bytes(PAGE*count), "heap wipe")

        def leaf(va):
            pt = word(end, 2*PAGE+8*(va>>21)) & -PAGE
            return word(end, pfns.index(pt)*PAGE+8*((va>>12) & 511)) & ~0x60
        for va in range(self.ro, self.end, PAGE):
            require(leaf(va) == (NX | 5 | (leaf(va) & 0x000ffffffffff000)), "RELRO writable")
        for index, p in enumerate(pfns[self.count:]):
            require(leaf(self.heap+index*PAGE) == (NX | 7 | p), "heap NX or alias")
        require(leaf(self.heap+(count-self.count)*PAGE) == 0, "page above brk")
        print(f"libc slot {slot} | TLS, guards, RELRO, heap, wipe | tbss={m-n} zero "
              f"RO={(self.end-self.ro)//PAGE} pages frames={self.count}+{count-self.count}")


def compare(qemu, kernel, status):
    args = ["42"] if status else []
    native = sp.run(["hello-libc", *args], executable=LIBC, capture_output=True, timeout=5)
    require((native.stdout, native.stderr, native.returncode) == (b"Merhaba\n", b"", status),
            "Linux stdout, stderr or status")
    linux_trace(args)
    serial, _, count, _ = apps.run(qemu, kernel, [LIBC, LIBC], bool(args), Reference(status))
    expected = b"APP BEGIN\n"+native.stdout+f"\nAPP EXIT {status} REAP {count} OK\n".encode()
    require(serial == 2*expected, "libc bytes or exit")
    print(f"hello-libc {status} | Linux stdout={native.stdout.hex()} stderr=empty exit={status} "
          f"| Avis stdout={native.stdout.hex()} stderr=empty exit={status} x2 cmp=0")


FAULTS = {
    # Expected CPU page-fault error, CR2 relative to heap (or fixed guard), live heap count.
    "BRK_HIGH": (6, PAGE, 1), "BRK_SHRINK": (6, 0, 0), "HEAP_NX": (21, 0, 1),
    "MP_NX": (21, 0x402000, 0), "MP_RO": (7, 0, 1), "STACK_LOW": (6, STACK-15*PAGE-8, 0), "STACK_HIGH": (6, STACK+PAGE, 0)
}


def fault(qemu, kernel, name):
    file = BUILD/name
    error, address, extra = FAULTS[name]
    pages = apps.expected_pages(file.read_bytes(), False)
    if address <= PAGE:
        address += max(va for va in pages if va < 0x3fe00000)+PAGE
    serial, events, _, _ = apps.run(qemu, kernel, [file, HELLO])
    count = apps.frame_count(pages)+extra
    expected = f"APP BEGIN\n\nAPP FAULT 14 {error} REAP {count} OK\n".encode()
    faults = [(v, e, r["CR2"]) for v, e, _, r in events if v != 32]
    require(serial == expected+apps.success(HELLO) and faults == [(14, error, address)],
            name+" isolation")
    print(f"{name} | PF 14/{error} then next | exact CR2, {count} freed, next exit=0")


class Shrink:
    """Observe retired pages while the old supervisor alias is still valid."""
    def entry(self, work, sym):
        return ""

    def release(self, work, sym):
        return ""

    def __call__(self, work, sym):
        return rf'''set $prev = 0
set $drops = 0
hbreak *{sym["app_window"]}
commands
silent
if $rsi && $rsi < $prev
  eval "dump binary memory {work}/drop%d 0x%x 0x%x", $drops, 0x200000+$rsi*4096, 0x200000+$prev*4096
  set $drops = $drops + 1
end
set $prev = $rsi
continue
end
hbreak *{sym["give_page_g"]}
commands
silent
printf "FREE %lx %lx %lx\n", $drops, $rdx, $states[$rdx>>12]
continue
end
'''

    def check(self, work, sym, output, low):
        frees = rows(output, "FREE")
        require(len(list(work.glob("drop*"))) == 2, "shrink count")
        for i in range(2):
            require((work/f"drop{i}").read_bytes() == bytes(64*PAGE), "shrink wipe")
            retired = [(p, state) for n, p, state in frees if n == i+1][:128]
            pfns = [p for p, _ in retired[::2]]
            require(len(set(pfns)) == 64 and retired == [(p, s) for p in pfns for s in (2, 1)],
                    "shrink double free")


def contract(qemu, kernel, observe=False):
    file = BUILD/"libc-contract"
    serial, events, _, _ = apps.run(qemu, kernel, [file, HELLO], inspect=Shrink() if observe else False)
    require(serial == apps.success(file, b"", "EXIT 170")+apps.success(HELLO)
            and all(e[0] == 32 for e in events), f"observed {serial!r} libc contract")
    print("libc ABI | fd, stat, limits, FS, TID, robust, link, random, rseq, protect, brk | "
          "all steps, exit_group(426) -> 170, next exit=0")


class HostFP:
    def entry(self, work, sym):
        return "set $mxcsr = 0x3f80\n"

    def release(self, work, sym):
        return ""

    def __call__(self, work, sym):
        return ""

    def check(self, work, sym, output, low):
        pass


def brk_limit(qemu, kernel):
    file = BUILD/"brk-limit"
    serial, events, _, _ = apps.run(qemu, kernel, [file, HELLO], inspect=False)
    require(serial == apps.success(file, b"")+apps.success(HELLO)
            and all(e[0] == 32 for e in events), f"observed {serial!r} brk limit")
    print("brk limit | reject growth past LOAD_END | exit=0, 25 frames, next exit=0")


def fp(qemu, kernel):
    file = BUILD/"fp"
    sym = apps.read_symbols(file)
    serial, events, _, _ = apps.run(qemu, kernel, [file, file], inspect=HostFP())
    require(serial == apps.success(file, b"F")*2, "FP save or restore")
    hits = [r for v, e, _, r in events if (v, e) == (32, 0)
            and sym["wait_start"] <= r["RIP"] < sym["wait_end"]]
    require(len(hits) >= 2 and all(not r["CR0"] & 12 and r["CR4"] & 0x40600 == 0x600
                                  for r in hits), "FP timer or control")
    print(f"FP x2 | x87, XMM0..15, MXCSR after write + PIT | 416 bytes match, {len(hits)} IRQs in loop")


def disassembly(kernel):
    for path in (kernel, BUILD/"fp", BUILD/"libc-contract"):
        code = sp.check_output(["objdump", "-d", "--no-show-raw-insn", path], text=True, timeout=10)
        vector = set()
        for op, args in re.findall(r"^\s*[0-9a-f]+:\s+(\w+)(.*)$", code, re.M):
            require(not op.startswith(("v", "xsave", "xrstor")) and not re.search(r"%[yz]mm", args),
                    "extended vector instruction")
            if "%xmm" in args:
                vector.add(op)
        require(vector == ({"movd", "pshufd"} if path == BUILD/"fp" else set()), "SSE2 ceiling")
        if path == kernel:
            require("fxsave64" in code and "fxrstor64" in code, "missing FP switch")
        print(f"{path} | no AVX, XSAVE | XMM={sorted(vector)}")


def module(qemu, kernel, what):
    # Change only the first descriptor, before the physical map is parsed.
    # These are not ELF files. An out-of-window descriptor and a low-address
    # descriptor must be rejected before either byte range is mapped.
    base = {"window": (0x2400000, 0x2400010), "ram": (0x500, 0x510),
            "oversize": (0x200000, 0x7fc3000), "reversed": (0x200010, 0x200000)}[what]
    serial, _, _, _ = apps.run(qemu, kernel, [HELLO, HELLO], bad_module=base)
    require(serial == b"ELF REJECT 44\n"+apps.success(HELLO), what+" module bound")
    print(f"module {what} | reject 44 | ELF REJECT 44 + next OK")


def long_name(qemu, kernel):
    with apps.TemporaryDirectory() as tmp:
        path = Path(tmp)/("a"*64)
        path.write_bytes(HELLO.read_bytes())
        apps.reject(qemu, kernel, path, 45)
        print("module basename | reject 45 | ELF REJECT 45 + next OK")


if __name__ == "__main__":
    signal.signal(signal.SIGALRM, apps.timeout)
    print("Denenen | Beklenen | Gözlenen")
    print("hello-libc", LIBC.stat().st_size, hashlib.sha256(LIBC.read_bytes()).hexdigest())
    for code in (0, 42):
        compare(*sys.argv[1:], code)
    disassembly(sys.argv[2])
    contract(*sys.argv[1:], observe=True)
    brk_limit(*sys.argv[1:])
    fp(*sys.argv[1:])
    for case in FAULTS:
        fault(*sys.argv[1:], case)
    for case in ("window", "ram", "oversize", "reversed"):
        module(*sys.argv[1:], case)
    long_name(*sys.argv[1:])
