"""Run faulting kernel fixtures and remove one protection per private build."""
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import signal
import subprocess
import sys
from tempfile import TemporaryDirectory

import boot
from test_boot import reject

ARCH = "arch/x86_64/"
IRQ = ARCH + "interrupts.S"
BOOT = ARCH + "boot.S"
VM = ARCH + "spaces.S"
PAGES = "src/pages.goose"

# Actual CPL0 faults. A write that succeeds must reach a distinct failure stop.
# name: injected instruction, expected vector, error, target symbol, offset
FAULTS = {
    "text": ("movb $0, _start", 14, 3, "_start", 0),
    "rodata": ("movb $0, ro_start", 14, 3, "ro_start", 0),
    "low": ("movb $0, pool-1", 14, 2, "pool", -1),
    "high": ("movb $0, pool+8192", 14, 2, "pool", 8192),
    "overflow": ("mov $pool, %esp\n    push %rax", 8, 0, None, 0),
    "invalid": ("ud2", 6, 0, None, 0),
}


def fixture(name):
    if name == "ssp":
        return ARCH + "serial.S", "serial_init:", "serial_init:\n    xorq $1, __stack_chk_guard(%rip)"
    if name == "ticks":
        return IRQ, ".Ltick:", "    movq $-1, irq_ticks(%rip)\n.Ltick:"
    return (IRQ, "irq_probe:", f"""irq_probe:
    {FAULTS[name][0]}
    mov $0xe5ff, %edi
    jmp stop_boot""")


def probe(qemu, image, name):
    # Executed as a child so that a timeout or a build failure cannot be
    # mistaken for a successful rejection by the oracle.
    def expired(*_):
        raise SystemExit("QEMU probe timeout")

    signal.signal(signal.SIGALRM, expired)
    signal.alarm(10)
    root = Path(image).parent
    trace, serial = root / "trace", root / "serial"
    names = subprocess.check_output(["nm", image], text=True)
    sym = {n: int(a, 16) for a, _, n in map(str.split, names.splitlines())}
    cmd = [qemu, "-machine", "pc-i440fx-11.1,accel=tcg", "-cpu", boot.CPU, "-smp", "1",
           "-icount", "shift=5",
           "-m", "128M", "-nodefaults", "-display", "none", "-no-reboot", "-kernel", image,
           "-d", "int", "-D", str(trace), "-serial", f"file:{serial}", "-qmp", "stdio"]
    with subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as vm:
        try:
            if "QMP" not in json.loads(vm.stdout.readline()):
                raise SystemExit("No monitor greeting")
            boot.monitor(vm, "qmp_capabilities")
            regs, rax = boot.wait_idle(vm, sym)
            read, _ = boot.snapshot(vm, sym, root / "low.bin")
            boot.monitor(vm, "quit")
            vm.wait(timeout=3)
        finally:
            if vm.poll() is None:
                vm.kill()
    result = {"ssp": 0xe501, "ticks": 0xe120}.get(name)
    if result is None:
        _, vector, error, target, displacement = FAULTS[name]
        result = 0xe100 | vector
    if rax != result:
        raise SystemExit(f"{name}: wrong halt {rax:#x}, expected {result:#x}")
    expected = b"AVIS\n"
    if name != "ssp":
        expected += b"".join(f"A={i}\nB={i}\n".encode() for i in range(1, 6))
        expected += b"FINAL A=5 B=5 CANARY OK\n"
    if serial.read_bytes() != expected:
        raise SystemExit(f"{name}: unexpected failure log withheld")
    if name == "ticks" and read(sym["irq_ticks"]) != (1 << 64) - 1:
        raise SystemExit("Wrapped IRQ counter")
    if name in FAULTS:
        events = list(boot.interrupt_log(trace))
        if not events or events[-1][:3] != (vector, error, 0):
            raise SystemExit(f"{name}: wrong exception or privilege")
        cpu = events[-1][3]
        if target and (cpu["CR2"] != sym[target] + displacement or cpu["RIP"] != sym["irq_probe"]):
            raise SystemExit(f"{name}: wrong fault address")
        if vector == 8 and f"RSP={sym['emergency_top'] - 184:016x}" not in regs:
            raise SystemExit("Double fault did not use IST1")
    print(f"Kernel {name}: CS64 HLT=1 IF=DF=0 RAX={rax:#x}, COM1 OK")


def copy_sources(work):
    for name in ("Makefile", "kernel.goose", "tests.goose"):
        shutil.copy(name, work)
    for name in ("arch", "src"):
        shutil.copytree(name, work / name)


def edit(work, change):
    path, old, new = change
    source = work / path
    content = source.read_text()
    if content.count(old) != 1:
        raise SystemExit(f"Stale injection in {path}: {old}")
    source.write_text(content.replace(old, new))


def kernel_tests(goose, qemu):
    # Compare each probe with an otherwise identical copy missing its check.
    # The fallback must fire if the processor no longer raises the exception.
    tests = [
        ("text", (BOOT, "jb .Lpte", "jae 9f\n    or $2, %eax\n    jmp .Lpte\n9:")),
        ("rodata", (BOOT, "jb .Lnx", "nop")),
        ("low", (BOOT, "jz .Lnext", "nop")),
        ("high", (BOOT, "je .Lnext", "nop")),
        ("overflow", (BOOT, "jz .Lnext", "nop")),
        ("invalid", (IRQ, ".Ltrap:", ".Ltrap:\n    addq $2, 136(%rsp)\n    jmp .Lrestore")),
        ("ssp", ("Makefile", "-fstack-protector-all", "-fno-stack-protector")),
        ("ticks", (IRQ, "je .Ltrap\n    incq irq_ticks", "nop\n    incq irq_ticks")),
        ("text", (BOOT, "0x80010000", "0x80000000")),
    ]
    for name, change in tests:
        with TemporaryDirectory() as tmp:
            work = Path(tmp)
            copy_sources(work)
            edit(work, fixture(name))
            for negative in (False, True):
                if negative:
                    edit(work, change)
                subprocess.run(["make", "-s", f"GOOSE={goose}", "avis-kernel"], cwd=work,
                               check=True, timeout=30)
                cmd = [sys.executable, "-B", __file__, "--probe", qemu, str(work/"avis-kernel"), name]
                run = subprocess.run(cmd, capture_output=True, text=True, timeout=13)
                if not negative:
                    if run.returncode:
                        raise SystemExit(run.stderr)
                    print(run.stdout.strip(), flush=True)
                else:
                    wrong = "0x41564953" if name == "ssp" else "0xe5ff"
                    reason = "Wrapped IRQ counter" if name == "ticks" else f"{name}: wrong halt {wrong},"
                    if run.returncode != 1 or not run.stderr.startswith(reason):
                        raise SystemExit(f"{name}: unexpected result {run.returncode} {run.stdout} {run.stderr}")
                    print(f"Rejected {name} without {change[1].splitlines()[0]} (exit 1): "
                          f"{run.stderr.strip()}", flush=True)


def user_tests(goose, qemu):
    def check(name, old, new, expected, path=VM):
        reject(goose, qemu, name, path, old, new, expected)

    # Grant access only to the probed page in one fixture. The negative
    # test must reach Ring 3 and take the explicit unexpected-success path.
    state_error = ["USER STATE FAIL", "RAX=0xe407 HLT=1"]
    pdpt = "movq $pd+3, WINDOW+4096"
    for trial, op in ((1, "write"), (2, "read")):
        check("kernel " + op, pdpt, f"""{pdpt}
    cmp ${trial}, %r11
    jne 9f
    orq $4, WINDOW+4096
    orq $4, pd+128(%rip)
    mov pd+128(%rip), %rax
    and $-5, %rax
    mov %rax, scratch_pt+56(%rip)
    invlpg 0x207000
    orq $4, 0x207000
    movq $0, scratch_pt+56(%rip)
    invlpg 0x207000
9:""", state_error)
    stack = "mov %rax, WINDOW+12288+24"
    for side, offset in (("low", 16), ("high", 32)):
        check("mapped user guard " + side, stack,
              f"{stack}\n    mov %rax, WINDOW+12288+{offset}", state_error)
    # Break only the first pair. Final tables and COM1 remain correct.
    check("first pair B high guard", stack, f"""{stack}
    test %r11, %r11
    jne 9f
    test %r8, %r8
    jz 9f
    mov %rax, WINDOW+12288+32
9:""", ["Pair 1 B: bad high guard at creation", "RAX=0x41564953"])
    retire = "test %rdx, %rdx\n    jnz .Lunmap"
    check("first pair residual data", retire, f"""cmp $1, %rdx
    jne 9f
    test %r11, %r11
    jne 9f
    movb $0x5a, WINDOW+20480
9:  {retire}""", ["Nonzero at release: pair 1 A frame 5, pair 1 B frame 5", "RAX=0x41564953"])
    check("user CLI allowed", "movq $2, 152(%r10)", "movq $0x3002, 152(%r10)", state_error)
    check("shared private data", "mov 40(%r9), %rax",
          "mov 40(%r9), %rax\n    test %r8, %r8\n    jz 9f\n    mov -16(%r9), %rax\n9:", state_error)
    check("changed user return", "irq_resume:", """irq_resume:
    cmpq $0x40003ff8, 24(%rsp)
    jne 9f
    xor $1, %r15
9:""", ["after irq_resume", "changed R15", "RAX=0x41564953"], IRQ)
    check("dirty frame reuse", "rep stosq\n    mov $WINDOW, %edi", "nop\n    mov $WINDOW, %edi",
          ["RAX=0xe405"])
    check("missing dirty pattern", "rep stosq\n    xor %eax, %eax",
          "nop\n    xor %eax, %eax", ["RAX=0xe405"])
    check("omitted release", "if !give_page(states, physical[base + i]) { return false; }",
          "", ["RAX=0xe406"], "src/spaces.goose")
    for name, old, new in (("unaligned", "addr % PAGE != 0 || ", ""),
                           ("double", "states[p] != IN_USE", "states[p] == 0"),
                           ("out-of-range", "p >= states.len || ", "p >= states.len { return true; }\n    if ")):
        check(name + " free", old, new, ["INVALID PAGE", "RAX=0xe302"], PAGES)
    site = "mov %rsi, boot_info(%rip)"
    check("wrapping Multiboot record", site, site + """
    movl 48(%rsi), %eax
    movq $-2, 4(%rax)
    movq $3, 12(%rax)""", ["INVALID MAP", "RAX=0xe301"], BOOT)
    line = 'report("PF A KERNEL READ STOP\\n");'
    check("private serial output", line, line + ' report("0x12345678\\n");',
          ["non-public output withheld"], "src/spaces.goose")


def arithmetic_tests(goose):
    for name, source, old, new in (
            ("address wrap", PAGES, "size <= ~base", "size <= (~base | base)"),
            ("size wrap", PAGES, "count <= 0x7fffffffffffffff / width", "count >= 0"),
            ("queue index", "src/scheduler.goose", "s.current >= SLOT_COUNT", "false"),
            ("invalid frame", PAGES, "if p >= states.len || states[p] != IN_USE",
             "if p >= states.len { return false; }\n    if states[p] == 0 { return true; }\n    if states[p] != IN_USE")):
        with TemporaryDirectory() as tmp:
            work = Path(tmp)
            copy_sources(work)
            edit(work, (source, old, new))
            run = subprocess.run([goose, "run", "-g", "tests.goose"], cwd=work,
                                 capture_output=True, text=True, timeout=30)
            detail = run.stdout + run.stderr
            fn = "test_pages" if name == "invalid frame" else "test_limits"
            if run.returncode != 1 or "assert failed" not in detail or "at " + fn not in detail:
                raise SystemExit(f"{name}: expected failed assertion in {fn}, got {detail}")
            print(f"Rejected {name} (exit 1): {fn}", flush=True)


OBJECTS = ("build/kernel.o", "build/entry.o")


def check_flags(goose):
    # Replay each expanded compilation command in its original order. GCC
    # reports -fno-strict-overflow through its two effective wrap options.
    required = {"-fstack-protector-all": "[enabled]", "-fstack-clash-protection": "[enabled]",
                "-mstack-protector-guard=": "global", "-mgeneral-regs-only": "[enabled]",
                "-mred-zone": "[disabled]", "-fwrapv": "[enabled]", "-fwrapv-pointer": "[enabled]"}
    recipes = subprocess.check_output(["make", "-Bn", f"GOOSE={goose}", "avis-kernel"],
                                      text=True, timeout=15)
    commands = [shlex.split(line) for line in recipes.replace("\\\n", " ").splitlines() if " -c " in line]
    errors = []
    for obj in OBJECTS:
        matches = [cmd for cmd in commands if "-o" in cmd and cmd[cmd.index("-o")+1] == obj]
        if len(matches) != 1:
            raise SystemExit(f"{obj}: expected exactly one compilation command")
        cmd = matches[0]
        cmd[cmd.index("-o")+1] = os.devnull
        report = subprocess.check_output(cmd + ["-Q", "--help=common", "--help=target"],
                                         env=dict(os.environ, LC_ALL="C"), text=True, timeout=15)
        actual = dict(re.findall(r"^[ \t]+(-\S+)[ \t]+(\S+)[ \t]*$", report, re.M))
        for option, expected in required.items():
            if actual.get(option) != expected:
                errors.append(f"{obj}: {option} {actual.get(option, 'unknown')}, expected {expected}")
    if errors:
        raise SystemExit("\n".join(errors))


def check_override(goose):
    with TemporaryDirectory() as tmp:
        work = Path(tmp)
        copy_sources(work)
        edit(work, ("Makefile", "-Wextra -Werror", "-Wextra -Werror -fno-stack-clash-protection"))
        subprocess.run(["make", "-s", f"GOOSE={goose}", "avis-kernel"], cwd=work,
                       check=True, timeout=30)
        result = subprocess.run([sys.executable, "-B", __file__, "--flags", goose], cwd=work,
                                capture_output=True, text=True, timeout=50)
        expected = [f"{obj}: -fstack-clash-protection [disabled], expected [enabled]" for obj in OBJECTS]
        if result.returncode != 1 or result.stderr.splitlines() != expected:
            raise SystemExit(f"Unexpected GCC override result {result.returncode}: {result.stderr}")
        print("Rejected trailing -fno-stack-clash-protection (exit 1) on both objects", flush=True)


def check_hardening(goose):
    check_flags(goose)
    for fn in ("kernel_entry", "avis_boot", "avis_step", "avis_irq", "avis_pages", "avis_reap",
               "avis_load", "avis_release", "avis_app_event", "avis_deadline"):
        code = subprocess.check_output(["objdump", "-d", "--disassemble=" + fn, "avis-kernel"],
                                       text=True, timeout=5)
        if code.count("<__stack_chk_guard>") < 2 or not re.search(r"callq? .*<__stack_chk_fail>", code):
            raise SystemExit(f"Missing stack protector in {fn}")
    print("GCC: effective hardening flags and stack guard code OK for kernel.o and entry.o", flush=True)


def check_records(matrix):
    rows = [s.strip("|").split("|") for s in matrix.splitlines() if re.match(r"^\| \d+ ", s)]
    if len(rows) != 51:
        raise ValueError("Expected 51 controls")
    for i, row in enumerate(rows, 1):
        number, name, phase, status, evidence = (s.strip() for s in row)
        if str(i) != number or not name or not phase or status not in {"uygulandı", "kısmen", "yok", "kapsam dışı"}:
            raise ValueError(f"Bad control {i}")
        links = re.findall(r"\]\(([^)]+)\)", evidence)
        if not links or any(not (Path("docs") / link).is_file() for link in links):
            raise ValueError(f"Missing evidence for {i}")
        if i == 13:
            required = {"../tests/dynamic.py", "../tests/slides.py", "../tests/progs/slides.c",
                        "../arch/x86_64/relocate.S", "../arch/x86_64/relocate.py"}
            if phase != "3-6" or status != "uygulandı" or not required.issubset(links):
                raise ValueError("Missing ASLR evidence or wrong status")
        elif i == 18:
            required = {"../tests/boot.py", "../tests/protection.py", "../arch/x86_64/boot.S",
                        "../arch/x86_64/interrupts.S", "../arch/x86_64/spaces.S", "TESTING.md"}
            if phase != "1 ve 3" or status != "uygulandı" or not required.issubset(links):
                raise ValueError("Missing CPU protection evidence or wrong status")
        elif i == 23:
            required = {"../tests/apps.py", "../tests/libc.py", "../tests/test_apps.py",
                        "../src/loader.goose", "../tests/quotas.py", "../tests/resources.py",
                        "../tests/progs/resources.c", "../tests/rights.py"}
            if phase != "2" or status != "uygulandı" or not required.issubset(links):
                raise ValueError("Missing resource limits evidence or wrong status")
        elif i in (19, 20, 28):
            if phase != "2" or status != "kısmen" or not {"../tests/apps.py", "../tests/libc.py"}.issubset(links):
                raise ValueError(f"Expected bounded ELF/syscall evidence for {i}")
        elif i == 21:
            required = {"../tests/disk.py", "../tests/fileio.py", "../src/files.goose",
                        "../tests/rights.py", "../tests/progs/rights.c"}
            if phase != "3" or status != "uygulandı" or not required.issubset(links):
                raise ValueError("Missing descriptor authority evidence or wrong status")
        elif i == 22:
            required = {"../tests/disk.py", "../tests/fileio.py", "../src/application.goose",
                        "../tests/identity.py", "../tests/progs/identity.c"}
            if phase != "3" or status != "uygulandı" or not required.issubset(links):
                raise ValueError("Missing identity evidence or wrong status")
        elif i == 32:
            required = {"../tests/disk.py", "../tests/fileio.py", "../src/disk.goose",
                        "../tests/permissions.py", "../tests/progs/permissions.c"}
            if phase != "3" or status != "uygulandı" or not required.issubset(links):
                raise ValueError("Missing permissions evidence or wrong status")
        elif i == 33:
            required = {"../tests/disk.py", "../tests/fileio.py", "../src/files.goose",
                        "../tests/paths.py", "../tests/progs/paths.c"}
            if phase != "3-4" or status != "uygulandı" or not required.issubset(links):
                raise ValueError("Missing paths evidence or wrong status")
        elif i == 34:
            required = {"../tests/disk.py", "../tests/fileio.py", "../src/disk.goose",
                        "../tests/media.py", "../tests/progs/media.c"}
            if phase != "3" or status != "uygulandı" or not required.issubset(links):
                raise ValueError("Missing media evidence or wrong status")
        elif i == 30:
            if phase != "4" or status != "kısmen" or not {
                "../tests/test_package.py", "../tests/appimage/avis-appimage.c"
            }.issubset(links):
                raise ValueError("Expected narrow Type 2 evidence")
        elif i == 35:
            if phase != "2-3" or status != "uygulandı" or not {
                "../tests/dynamic.py", "../src/loader.goose", "../src/vma.goose",
                "../tests/library.py", "../tests/progs/dyn-map.c"
            }.issubset(links):
                raise ValueError("Missing dynamic linker evidence or wrong status")
        elif i == 45:
            required = {"../arch/x86_64/boot.S", "../tests/libc.py", "../tests/entropy.py",
                        "../tests/progs/entropy.S"}
            if (phase != "3-6" or status != "uygulandı" or "kriptografik değildir" not in evidence
                    or not required.issubset(links)):
                raise ValueError("Missing RNG evidence or wrong status")
        elif phase.startswith(("2", "3", "4", "5", "6")) and status not in {"yok", "kapsam dışı"}:
            raise ValueError(f"Premature claim for {i}")


def documentation():
    docs = ("SECURITY", "THREAT_MODEL", "TESTING", "ARCHITECTURE", "COMPATIBILITY", "ROADMAP")
    for path in [Path("README.md"), *(Path(f"docs/{name}.md") for name in docs)]:
        text = path.read_text()
        if ("henüz uygulama çalıştırmıyor" in text or "hello-static" not in text
                or "hello-libc" not in text or "tüm Windows değil" not in text):
            raise SystemExit(f"Missing scope in {path}")
    ledger = Path("docs/COMPATIBILITY.md").read_text()
    if not re.search(r"^\| hello-static \| 1 \| konsol \| çalışıyor \|.*\.\./tests/apps.py", ledger, re.M):
        raise SystemExit("Missing tested compatibility row")
    if not re.search(r"^\| hello-libc \| 1 \| konsol \| çalışıyor \|.*\.\./tests/libc.py", ledger, re.M):
        raise SystemExit("Missing static libc evidence")
    matrix = Path("docs/SECURITY.md").read_text()
    check_records(matrix)
    for number, kind, refs in (
        (13, "ASLR", ("../tests/dynamic.py", "../tests/slides.py", "../tests/progs/slides.c",
                      "../arch/x86_64/relocate.S", "../arch/x86_64/relocate.py")),
        (18, "CPU protection", ("../tests/boot.py", "../tests/protection.py", "../arch/x86_64/boot.S",
                                "../arch/x86_64/interrupts.S", "../arch/x86_64/spaces.S", "TESTING.md")),
        (35, "dynamic linker", ("../tests/dynamic.py", "../src/loader.goose", "../src/vma.goose",
                                "../tests/library.py", "../tests/progs/dyn-map.c")),
        (21, "descriptor authority", ("../src/files.goose", "../tests/rights.py", "../tests/progs/rights.c")),
        (22, "identity", ("../src/application.goose", "../tests/identity.py", "../tests/progs/identity.c")),
        (23, "resource limits", ("../tests/apps.py", "../tests/libc.py", "../tests/test_apps.py",
                                 "../src/loader.goose", "../tests/quotas.py", "../tests/resources.py",
                                 "../tests/progs/resources.c", "../tests/rights.py")),
        (32, "permissions", ("../src/disk.goose", "../tests/permissions.py", "../tests/progs/permissions.c")),
        (34, "media", ("../src/disk.goose", "../tests/media.py", "../tests/progs/media.c")),
        (33, "paths", ("../src/files.goose", "../tests/paths.py", "../tests/progs/paths.c")),
    ):
        common = () if number in (13,18,23,35) else ("../tests/disk.py", "../tests/fileio.py")
        for ref in (*common, *refs):
            rows = matrix.splitlines()
            row = next(i for i, line in enumerate(rows) if line.startswith(f"| {number} |"))
            rows[row] = rows[row].replace(ref, "../tests/boot.py" if number == 23 else "../tests/apps.py")
            try:
                check_records("\n".join(rows))
            except ValueError as error:
                if str(error) != f"Missing {kind} evidence or wrong status":
                    raise
            else:
                raise SystemExit(f"Missing {kind} evidence accepted: {ref}")
    try:
        check_records(matrix.replace("../tests/entropy.py", "../tests/apps.py"))
    except ValueError as error:
        if str(error) != "Missing RNG evidence or wrong status":
            raise
    else:
        raise SystemExit("Missing RNG failure tests passed")
    try:
        check_records(matrix.replace("| 1 | Tehdit modeli", "| ? | Tehdit modeli"))
    except ValueError:
        print("Security matrix: 51 controls, local evidence links, incomplete list rejected", flush=True)
    else:
        raise SystemExit("Incomplete security matrix passed")


if __name__ == "__main__":
    if sys.argv[1] == "--probe":
        probe(*sys.argv[2:])
    elif sys.argv[1] == "--flags":
        check_flags(sys.argv[2])
    else:
        documentation()
        check_hardening(sys.argv[1])
        check_override(sys.argv[1])
        user_tests(*sys.argv[1:])
        arithmetic_tests(sys.argv[1])
        kernel_tests(*sys.argv[1:])
