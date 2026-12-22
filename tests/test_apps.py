"""Remove a single guard in each private guest. A build error or timeout is never a pass."""
from concurrent.futures import ThreadPoolExecutor
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
import re
import shutil
import signal
import subprocess as sp
import sys
from tempfile import TemporaryDirectory

import apps
import libc
import security

IMAGE = "src/application.goose"
SYS = "src/syscall.goose"
ENTRY = "arch/x86_64/application.S"
LOADER = "src/loader.goose"
FAULT = "tests/progs/fault.S"

# Exercise two hard-to-observe states without adding test branches to the kernel.
WAIT = "result = console_write("
INIT = "construct(file, buf, next, launch, seeds);"
FIXTURES = {
    "irq": (SYS, WAIT, "if frame[11] == 257 && hold_ticks() == 0 { return 1; }\n        "+WAIT),
    "heap": (SYS, "map_owned(count);\n        for i in next-old",
             "map_owned(count); buf[(count-1)*PAGE] = 90;\n        for i in next-old"),
    "dirty": (IMAGE, INIT, "buf[nframes*PAGE-1] = 90;\n    "+INIT),
}


def cases():
    # Keep condition evaluation and skip just the rejection. Each public code
    # must fail its own file, even when another guard would later reject it.
    source = Path(LOADER).read_text()
    for n in (*range(1, 33), *range(36, 44)):
        line, = re.findall(r"^ +if .*?\{ return "+str(n)+r"; \}$", source, re.M)
        # Retain division by zero safety while dropping the power-of-two guard.
        weaker = line.replace("if ", "if (", 1).replace(" { return", ") && false { return")
        if n == 25:
            weaker = "        if alignment == 0 { return 25; }"
        yield f"check-{n}", str(n), LOADER, line, weaker
    yield "module-size", "33", IMAGE, "last-first > MAX_FILE", "last-first > MAX_FILE+1"
    yield "frame-budget", "34", IMAGE, "nframes > INITIAL_FRAMES", "nframes > INITIAL_FRAMES+1"

    for name, old, new in (
        ("fd", "fd != 2 { return -9; }\n    if length", "fd != 2 && fd != 3 { return -9; }\n    if length"),
        ("empty", "if length == 0 { return 0; }", ""),
        ("EINVAL", "if length > 0x7fffffffffffffff { return -22; }", ""),
        ("EFAULT", "length > USER_TOP - address { return -14;", "length > USER_TOP - address { return 0;"),
        ("unmapped", "if table < 3 || table >= nframes { return -1; }",
         "if table < 3 || table >= nframes { return first_leaf*PAGE; }"),
        ("second-page", "if copy_source(buf, pos) < 0 { return -14;", "if pos == start && copy_source(buf, pos) < 0 { return -14;"),
        ("split", "pos += part;", "pos = stop;"),
        ("short", "return length as i64;", "return length as i64 - 1;"),
        ("ENOSYS", "var result = -38;", "var result = 0;"),
        ("register", "\n    frame[14] = result as u64;", "\n    frame[3] = 0; frame[14] = result as u64;"),
        ("exit", "app_status = (frame[9] & 255) as i64;", "app_status = 1;"),
    ):
        yield name, "abi", SYS, old, new
    yield "exit7", "exit170", IMAGE, "decimal(app_status);", "decimal(app_status & 127);"
    yield "read-fault", "READ", SYS, "app_error = error;", "app_error = error & ~1;"
    yield "write-fault", "WRITE", SYS, "app_error = error;", "app_error = error & ~2;"
    yield "deadline", "SPIN", SYS, "elapsed >= 100", "elapsed >= 9"
    yield "deadline-99", "SPIN", SYS, "elapsed >= 100", "elapsed >= 99"
    yield "deadline-101", "SPIN", SYS, "elapsed >= 100", "elapsed >= 101"
    yield ("spin-syscall", "SPIN", FAULT, "1:  jmp 1b",
           "    mov $1, %eax\n    mov $1, %edi\n    xor %esi, %esi\n    xor %edx, %edx\n    syscall\n1:  jmp 1b")
    yield "defer", "irq", ENTRY, "movb $0, irq_pending(%rip)", "nop"
    yield "coalesce", "irq", ENTRY, "incq app_deferred(%rip)", "nop"
    yield "return", "hello", ENTRY, "push %r11", "push %r11\n    xorq $1, (%rsp)"
    yield "STAR", "hello", ENTRY, "mov $0x00100008, %edx", "mov $0x00180008, %edx"
    # On the second load the old value and operands are right, but the write is missing.
    yield "STAR-skip", "hello", ENTRY, "mov $0x00100008, %edx\n    wrmsr", (
        "mov $0x00100008, %edx\n    cmpq $0, 32(%rbx)\n    jne 9f\n    wrmsr\n9:")
    yield "LSTAR", "hello", ENTRY, "mov $app_syscall, %eax", "mov $app_syscall+1, %eax"
    yield "FMASK", "hello", ENTRY, "mov $0x47700, %eax", "mov $0x47500, %eax"
    yield "EFER.SCE", "hello", ENTRY, "or $1, %eax", "and $-2, %eax"
    yield "EFER.SCE-exit", "hello", ENTRY, "and $-2, %eax", "nop"
    yield "flags", "hello", ENTRY, "movq $0x202,", "movq $2,"
    yield "kstack", "hello", ENTRY, "mov $1024, %ecx", "mov $1, %ecx"
    yield "close", "abi", IMAGE, "map_owned(0);", ""
    yield "dirty-entry", "dirty", IMAGE, "vm_wipe(buf,i*PAGE); }\n    put64(buf, 0", "buf[i*PAGE] &= 255; }\n    put64(buf, 0"
    yield "dirty-exit", "abi", IMAGE, "vm_wipe(buf,i*PAGE); }\n    for i in nframes", "buf[i*PAGE] &= 255; }\n    for i in nframes"
    # Select normal exit only. Default signal delivery has its own teardown.
    exit_path = "app_live = false;\n        return 1;\n    }\n    if frame[17] < USER_BASE"
    yield "still-live", "abi", SYS, exit_path, exit_path.replace("false", "true")
    yield "double-free", "hello", IMAGE, " || give_page(states, addr)", ""
    for name, old, new in (
        ("privilege", "launch[3] | 3", "launch[3] | 7"),
        ("write-code", "if (flags & 2) != 0", "if (flags & 3) != 0"),
        ("execute-data", "(1 as u64) << 63", "(0 as u64) << 63"),
        ("stack-guard", "install(buf, STACK_BASE+j*PAGE, index+j, 6);",
         "install(buf, STACK_BASE+j*PAGE, index+j, 6); install(buf, STACK_BASE-PAGE, index, 6);"),
        ("auxv", "at+8, STACK_END-80", "at+8, STACK_END-79"),
        ("AT_ENTRY", "aux+24, image_pc", "aux+24, image_pc + 1"),
        ("AT_PHDR", "aux+40, phdr_va as u64", "aux+40, (phdr_va+8) as u64"),
    ):
        yield name, "hello", IMAGE, old, new

    # Multiple predicates share some reject codes. Exercise each independently.
    for sample, old, new in (
        ("unknown-flags", " || (flags & ~7) != 0", ""),
        ("tls-duplicate", "tls != 0 || ", ""),
        ("tls-offset-wrap", "off > file.len as u64 || ", ""),
        ("tls-kernel", "va < USER_BASE || va >= LOAD_END || m >", "va >= LOAD_END || m >"),
        ("tls-wrap", "va >= LOAD_END || m >", "m >"),
        ("tls-zero", "a == 0 || a > PAGE || (a & (a - 1)) != 0 || va % a != off % a",
         "a != 0 && (a > PAGE || (a & (a - 1)) != 0 || va % a != off % a)"),
        ("tls-align-limit", "a > PAGE || ", ""),
        ("tls-mismatch", " || va % a != off % a", ""),
        ("tls-source", "off == (s.offset as u64) + delta && ", "off <= MAX_FILE && "),
        ("tls-bss", "delta + size <= s.size as u64", "delta + size <= s.memory as u64"),
        ("tls-padding", "va + mem > (s.va + s.memory) as u64", "va + mem > (s.base + s.pages*PAGE) as u64"),
        ("relro-not-writable", "return (s.flags & 2) != 0;", "return true;"),
    ):
        yield "p3-"+sample, "elf-"+sample, LOADER, old, new
    yield "p3-module-nx", "reference", ENTRY, "bts $63, %rax\n    inc %rax", "nop\n    inc %rax"
    yield "p3-module-ro", "reference", ENTRY, "inc %rax\n    mov %rax, module_pt", "or $3, %rax\n    mov %rax, module_pt"
    yield "p3-module-pde", "reference", ENTRY, "movq $module_pt+1,", "movq $module_pt+3,"
    yield "p3-shrink-zero", "shrink", SYS, "let index = count+i;\n            put64(buf, leaf_offset((next+i)*PAGE), 0);\n            for j in PAGE { buf[index*PAGE+j] = 0; }", (
        "put64(buf, leaf_offset((next+i)*PAGE), 0);")
    yield "p3-shrink-double", "shrink", SYS, " || give_page(states, addr)", ""
    yield "p3-reserve", "oversize", "src/pages.goose", "stop <= 0x2400000", "stop <= states.len*PAGE"
    yield "p3-window", "window", IMAGE, "last > 0x2400000 || ", ""
    yield "p3-ram", "ram", IMAGE, " || !module_ram[module_index-1]", ""
    yield "p3-name", "name", IMAGE, "end-begin >=", "end-begin >"
    yield "p3-window-close", "hello", IMAGE, "module_window(0, 0);", ""
    yield "p3-upper-guard", "hello", IMAGE, "index += STACK_PAGES-1;", (
        "install(buf, STACK_END as i64, index, 6); index += STACK_PAGES-1;")
    yield "p3-seed", "hello", IMAGE, "PAGE-88, seeds[1]", "PAGE-88, 0"
    for key, offset, value in (
        ("PHENT", 72, "56"), ("RANDOM", 88, "STACK_END-96"), ("HWCAP", 104, "0x07000001"),
        ("IDs", "120+16*i", "identity as u64"), ("SECURE", 184, "0"), ("CLKTCK", 200, "100"),
        ("EXECFN", 216, "STACK_END-80"), ("NULL", 224, "0"),
    ):
        old = f"aux+{offset}, {value}"
        yield "p3-AT_"+key, "hello", IMAGE, old, old+"+1"

    for name, old, new in (
        ("stat-fd", "fd != 2 && !(console_boot && fd == 0) { return -9; }\n    var stat",
         "false { return -9; }\n    var stat"),
        ("stat-zero", "[0; 144]", "[90; 144]"),
        ("stat-links", "stat, 16, 1", "stat, 16, 2"),
        ("stat-mode", "0x2190", "0x2180"),
        ("stat-block", "stat, 56, PAGE", "stat, 56, 0"),
        ("span-RW", "if write &&", "if write && false &&"),
        ("span-all", "address, bytes.len as u64, true", "address, 1, true"),
        ("copy-tail", "i += part;", "i = bytes.len;"),
        ("limit-pid", "(pid != 0 && pid != 1) || ", "pid > 2 || "),
        ("limit-set", " || change != 0", " || change == 1"),
        ("limit-resource", "resource != 3 && resource != 7", "false"),
        ("limit-stack", "STACK_PAGES*PAGE", "PAGE"),
        ("limit-files", "else { 3 }", "else { 4 }"),
        ("limit-hard", "limits, 8, amount as u64", "limits, 8, 0"),
        ("FS-code", "if code != 0x1003 { return -22; }", ""),
        ("FS-low", "arg < USER_BASE || ", ""),
        ("FS-high", " || arg >= USER_TOP", ""),
        ("FS-page", "if !user_span(buf, arg, 1, false) { return -14; }", ""),
        ("FS-get", "value, 0, app_get_fs()", "value, 0, 0"),
        ("TID-span", "buf, a, 4, true", "buf, a, 1, true"),
        ("TID-result", "clear_tid = a; result = 1", "clear_tid = a; result = 2"),
        ("robust-size", "if b == 24", "if b <= 24"),
        ("robust-head", "buf, a, 24, false", "buf, a, 1, false"),
        ("link-dir", "dir != 0xffffff9c && dir != ~99", "dir == 0"),
        ("link-size", "size == 0 || size > 0x7fffffff", "size > 0x7fffffff"),
        ("link-max", " || size > 0x7fffffff", ""),
        ("link-path", "name.len+1", "name.len"),
        ("link-dest", "if !user_span(buf, dest, count, true) { return -14; }", "if !user_span(buf, dest, count, true) { return -22; }"),
        ("random-size", "size > 16 || flags > 1 { return -22;", "size > 16 || flags > 1 { return -1;"),
        ("random-flags", "size > 16 || flags > 1", "size > 16 || flags > 2"),
        ("random-result", "bytes, 8, seeds[1]", "bytes, 8, 0"),
        ("random-short", "bytes[0..size as i64]", "bytes[0..(((size as i64)+7) & ~7)]"),
        ("random-out", "size as i64]) != 0 { return -14;", "size as i64]) != 0 { return 0;"),
        ("rseq", "result = register_seq(buf,a,b,c,d);", "result = 0;"),
        ("protect-align", "address % PAGE != 0 || ", ""),
        ("protect-empty", "length == 0 || prot", "prot"),
        ("protect-bits", " || prot > 7", ""),
        ("protect-low", "address < USER_BASE || address >= USER_TOP || length > USER_TOP-address { return -1;",
         "address >= USER_TOP || length > USER_TOP-address { return -1;"),
        ("protect-high", "address >= USER_TOP || length > USER_TOP-address { return -1;",
         "address > USER_TOP || length > USER_TOP-address+PAGE { return -1;"),
        ("protect-overflow", " || length > USER_TOP-address { return -1;", " { return -1;"),
        ("protect-read", "(prot & 1) == 0 || ", ""),
        ("protect-WX", " || (prot & 6) == 6", ""),
        ("protect-X", "if (prot & 4) != 0 && (old & nx) != 0 { return -1; }", ""),
        ("protect-W", "if (prot & 2) != 0 && (old & 2) == 0 { return -1; }", ""),
        ("protect-range", "if copy_source(buf, va) < 0 { return -14; }", "if copy_source(buf, va) < 0 { return 0; }"),
        ("protect-RO", "pte &= ~2;", "pte |= 2;"),
        ("brk-low", "requested < heap_base as u64", "requested+1 < heap_base as u64"),
        ("brk-max", "heap_base+HEAP_PAGES*PAGE", "heap_base+HEAP_PAGES*PAGE+1"),
        ("brk-round", "(target+PAGE-1)/PAGE", "target/PAGE"),
        ("exit-group", " || number == 231", ""),
    ):
        yield "p3-"+name, "sys", SYS, old, new
    for name, old in (("TID", "clear_tid = a;"), ("robust", "robust_head = a;")):
        yield "p3-record-"+name, "reference", SYS, old, ""
    yield "p3-clear-TID", "sys", IMAGE, "clear_tid = 0;", ""
    yield "p3-clear-robust", "sys", IMAGE, "robust_head = 0;", ""
    yield "p3-FS-exit", "sys", ENTRY, "call app_set_fs\n    fxrstor64", "nop\n    fxrstor64"
    yield "p3-brk-unmap", "BRK_SHRINK", SYS, "put64(buf, leaf_offset((next+i)*PAGE), 0);", ""
    yield "p3-brk-limit", "brk-limit", SYS, " ||\n       requested > LOAD_END", ""
    yield "p3-protect-NX", "MP_NX", SYS, "pte |= nx;", "pte |= nx & 0;"
    yield "p3-brk-NX", "HEAP_NX", SYS, "(old+i)*PAGE, index, 6", "(old+i)*PAGE, index, 7"
    yield "p3-brk-zero", "heap", SYS, "let index = nframes+i;\n            for j in PAGE { buf[index*PAGE+j] = 0; }", (
        "let index = nframes+i;")
    for name, old, new in (
        ("CW", "0x037f", "0x077f"), ("MXCSR", "0x1f80", "0x3f80"),
        ("CR4", "or $0x600,", "or $0x200,"),
        ("save", "app_trap:\n    fxsave64 app_fp(%rip)", "app_trap:\n    nop"),
        ("restore", "fxrstor64 app_fp(%rip)", "nop"),
        ("host", "fxrstor64 host_fp(%rip)", "nop"),
        ("wipe", "mov $128, %ecx", "mov $64, %ecx"),
    ):
        yield "p3-fp-"+name, "fp", ENTRY, old, new


def probe(qemu, kernel, what, prog=None):
    if what == "shrink":
        libc.contract(qemu, kernel, observe=True)
    elif what in ("sys", "heap"):
        libc.contract(qemu, kernel)
    elif what == "fp":
        libc.fp(qemu, kernel)
    elif what == "brk-limit":
        libc.brk_limit(qemu, kernel)
    elif what == "reference":
        with redirect_stdout(StringIO()):
            apps.run(qemu, kernel, [libc.LIBC]*2, inspect=libc.Reference(0))
    elif what in ("window", "ram", "oversize"):
        libc.module(qemu, kernel, what)
    elif what == "name":
        libc.long_name(qemu, kernel)
    elif what in libc.FAULTS:
        libc.fault(qemu, kernel, what)
    elif what.startswith("elf-"):
        code, content = apps.malformed(apps.HELLO.read_bytes())[what[4:]]
        path = Path(kernel).parent/(what[4:]+".elf")
        path.write_bytes(content)
        apps.reject(qemu, kernel, path, code)
    elif what.isdigit():
        samples = apps.malformed(apps.HELLO.read_bytes())
        # Do not induce an out-of-range test read when omitting table bounds.
        name = "header-alias" if what == "15" else next(k for k, v in samples.items() if v[0] == int(what))
        path = Path(kernel).parent/(name+".elf")
        path.write_bytes(samples[name][1])
        apps.reject(qemu, kernel, path, int(what))
    elif what in ("hello", "dirty", "exit170"):
        apps.compare(qemu, kernel, 170 if what == "exit170" else 42)
    elif what in ("READ", "WRITE", "SPIN"):
        apps.isolation(qemu, kernel, what, prog)
    else:
        apps.contract(qemu, kernel, inspect=False, interrupt=what == "irq")


def expected_failure(name, what):
    if what.startswith("elf-"):
        return "expected ELF REJECT "+str(apps.malformed(apps.HELLO.read_bytes())[what[4:]][0])
    if what in libc.FAULTS:
        return what+" isolation"
    if what == "shrink":
        return "shrink wipe" if name.endswith("zero") else "shrink double free"
    if name.startswith("p3-"):
        return {
            "p3-module-nx": "module RO/NX", "p3-module-ro": "module RO/NX",
            "p3-module-pde": "module directory",
            "p3-window-close": "module window not closed", "p3-upper-guard": "guard or unexpected mapping",
            "p3-seed": "AT_RANDOM sample", "p3-fp-CR4": "FP timer or control",
            "p3-fp-host": "host FP at release",
            "p3-fp-wipe": "FP image not wiped", "p3-FS-exit": "FS not restored at release",
            "p3-clear-TID": "kernel stop 0xe605", "p3-clear-robust": "kernel stop 0xe605",
        }.get(name, {"hello": "ELF contents, zero fill or initial stack", "reference": "registration or FS",
                     "fp": "FP save or restore", "sys": "libc contract", "heap": "libc contract",
                     "brk-limit": "brk limit",
                     "oversize": "oversize module bound", "window": "window module bound", "ram": "ram module bound",
                     "name": "expected ELF REJECT 45"}[what])
    if what.isdigit():
        # Skipping the short-header or wrap check reaches Goose bounds checks.
        return "kernel stop 0xbad2" if what in ("1", "14") else f"expected ELF REJECT {what}"
    return {
        "read-fault": "READ isolation", "write-fault": "WRITE isolation",
        "exit7": "exit Linux=170 RDI.low8=[170, 170] Avis=[42, 42]",
        "deadline": "SPIN expected 100 ticks got 9",
        "deadline-99": "SPIN expected 100 ticks got 99",
        "deadline-101": "SPIN expected 100 ticks got 101",
        "spin-syscall": "SPIN expected 0 syscalls got 1",
        "defer": "pending at idle",
        "coalesce": "missing deferred IRQ", "return": "GPRs or actual iretq frame",
        "STAR": "expected 0x10000800000000 got 0x18000800000000 WRMSR STAR",
        "STAR-skip": "missing STAR write before user entry",
        "LSTAR": "WRMSR LSTAR", "EFER.SCE": "WRMSR EFER.SCE",
        "EFER.SCE-exit": "EFER.SCE not cleared at avis_release: 0xd01",
        "FMASK": "expected 0x47700 got 0x47500 WRMSR FMASK",
        "flags": "initial privilege frame",
        "kstack": "kernel stack not wiped", "close": "supervisor window not closed",
        "dirty-exit": "kernel stop 0xe603", "still-live": "kernel stop 0xe602",
        "double-free": "release or second free", "privilege": "kernel branch",
        "write-code": "PTE flags 0x5", "execute-data": "PTE flags 0x8000000000000005",
        "stack-guard": "guard or unexpected mapping",
    }.get(name, "syscall contract" if what == "abi" else "ELF contents, zero fill or initial stack")


def verify(goose, qemu, case):
    name, what, path, old, new = case
    user_prog = path == FAULT
    with TemporaryDirectory() as tmp:
        root = Path(tmp)
        security.copy_sources(root)
        if user_prog:
            (root/"tests").mkdir()
            shutil.copytree("tests/progs", root/"tests/progs")
        if what in FIXTURES:
            security.edit(root, FIXTURES[what])
        original = (root/path).read_bytes()
        target = f"build/{what}" if user_prog else "avis-kernel"
        kernel = Path("avis-kernel").resolve() if user_prog else root/"avis-kernel"
        extra = [str(root/target)] if user_prog else []

        def build():
            sp.run(["make", "-s", "GOOSE="+goose, target], cwd=root, check=True, timeout=30)

        def check(broken):
            result = sp.run([sys.executable, "-B", __file__, "--probe", qemu, kernel, what, *extra],
                            capture_output=True, text=True, timeout=45 if what in ("shrink", "reference") else 25)
            diagnosed = result.stdout.startswith("Mismatch ") and result.stdout.strip().endswith(
                expected_failure(name, what))
            if result.returncode != int(broken) or (broken and not diagnosed):
                raise RuntimeError(f"{name} broken={broken} exit={result.returncode} {result.stdout} {result.stderr}")
            return result.stdout.strip()

        security.edit(root, (path, old, new))
        build()
        repeats = 20 if name == "FMASK" else 1
        failures = [check(True) for _ in range(repeats)]
        if len(set(failures)) != 1:
            raise RuntimeError(f"{name} inconsistent diagnoses: {failures}")
        (root/path).write_bytes(original)
        build()
        if what not in FIXTURES and (root/target).read_bytes() != Path(target).read_bytes():
            raise RuntimeError(name+" did not rebuild the original image")
        check(False)
        repeat_log = f" ({repeats}/{repeats} identical)" if repeats > 1 else ""
        return f"App mutation {name} | 1 -> 0 | 1 -> 0 {failures[0]}{repeat_log}"


if __name__ == "__main__":
    if sys.argv[1] == "--probe":
        signal.signal(signal.SIGALRM, apps.timeout)
        try:
            probe(*sys.argv[2:])
        except apps.Mismatch as exc:
            print("Mismatch", exc)
            sys.exit(1)
    else:
        plan = list(cases())
        with ThreadPoolExecutor(max_workers=4) as pool:
            jobs = [pool.submit(verify, *sys.argv[1:], case) for case in plan]
            for job in jobs:
                print(job.result(), flush=True)
        print(f"App mutations | {len(plan)} red then green | {len(plan)} verified")
