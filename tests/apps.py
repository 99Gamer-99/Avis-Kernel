"""Execute external Multiboot modules. Linux only runs locally built hello variants."""
from pathlib import Path
from tempfile import TemporaryDirectory
import argparse
import hashlib
import json
import os
import random
import re
import signal
import struct
import subprocess as sp

import boot

PAGE = 4096
TOP = 0x40000000
STACK = TOP - 2 * PAGE
NX = 1 << 63
PH = struct.Struct("<II6Q")
BUILD = Path("build")
HELLO = BUILD / "hello-static"
HIGH_EXIT = BUILD / "hello-exit170"
CONTRACT = BUILD / "contract"
SEED = 0x41564953
CONSOLE = b"A\0Z\n" * 2 + bytes(258)
EXPECTED = {5: "kernel pointer", 6: "hole", 7: "bad second page", 8: "wrap",
            9: "SSIZE_MAX outside", 10: "negative", 11: "SSIZE_MAX+1", 12: "fd 0",
            13: "fd 3", 14: "wide fd", 15: "empty", 16: "unknown",
            17: "split", 18: "last byte", 19: "257 bytes"}
RESULTS = [-14]*5 + [-22]*2 + [-9]*3 + [0, -38, 4, 1, 257]


class Mismatch(Exception):
    pass


def require(condition, reason):
    if not condition:
        raise Mismatch(reason)


def header(data):
    entry, table = struct.unpack_from("<QQ", data, 24)
    count, = struct.unpack_from("<H", data, 56)
    return entry, table, list(PH.iter_unpack(data[table:table + count * PH.size]))


def changed(data, *patches):
    copy = bytearray(data)
    for offset, fmt, value in patches:
        struct.pack_into("<" + fmt, copy, offset, value)
    return bytes(copy)


def malformed(data):
    # Name and public rejection number. Mutate independent copies of hello.
    rng = random.Random(SEED)
    _, table, headers = header(data)
    h = table + PH.size
    stack = table + PH.size * next(i for i, ph in enumerate(headers) if ph[0] == 0x6474e551)
    bad = {
        "truncated": (1, data[:rng.randrange(1, 64)]),
        "magic": (2, changed(data, (0, "B", 0))),
        "elf32": (3, changed(data, (4, "B", 1))),
        "endian": (4, changed(data, (5, "B", 2))),
        "ident-version": (5, changed(data, (6, "B", 0))),
        "version": (6, changed(data, (20, "I", 2))),
        "ET_DYN": (7, changed(data, (16, "H", 3))),
        "ET_REL": (8, changed(data, (16, "H", 1))),
        "type": (9, changed(data, (16, "H", 4))),
        "machine": (10, changed(data, (18, "H", 183))),
        "ehsize": (11, changed(data, (52, "H", 63))),
        "phentsize": (12, changed(data, (54, "H", 55))),
        "phnum": (13, changed(data, (56, "H", 33))),
        "no-headers": (13, changed(data, (56, "H", 0))),
        "table-wrap": (14, changed(data, (32, "Q", 2**64-16))),
        "phoff": (15, changed(data, (32, "Q", len(data)+1))),
        "table-end": (15, changed(data, (32, "Q", len(data)-len(headers)*56+1))),
        "header-alias": (15, changed(data, (32, "Q", 1))),
        "PT_INTERP": (16, changed(data, (stack, "I", 3))),
        "interp-after-dynamic": (16, changed(data, (table, "I", 2), (stack, "I", 3))),
        "PT_DYNAMIC": (17, changed(data, (stack, "I", 2))),
        "exec-stack": (18, changed(data, (stack+4, "I", 7))),
        "PT_TLS": (19, changed(data, (stack, "I", 7))),
        "filesz": (20, changed(data, (h+32, "Q", headers[1][5]+1))),
        "offset-wrap": (21, changed(data, (h+8, "Q", 2**64-1))),
        "file-end": (22, changed(data, (h+8, "Q", len(data)-headers[1][5]+1))),
        "address-wrap": (23, changed(data, (h+16, "Q", 2**64-1))),
        "kernel": (24, changed(data, (h+16, "Q", 0x100000))),
        "beyond": (24, changed(data, (h+16, "Q", 0x3fe00000))),
        "span": (24, changed(data, (h+16, "Q", 0x3fdff000), (h+40, "Q", 4097))),
        "align": (25, changed(data, (h+48, "Q", 3))),
        "align-zero": (25, changed(data, (h+48, "Q", 0))),
        "congruence": (26, changed(data, (h+8, "Q", 4097))),
        "WX": (27, changed(data, (h+4, "I", 7))),
        "no-read": (28, changed(data, (h+4, "I", 1))),
        "overlap": (29, changed(data, (h+16, "Q", headers[0][3]))),
        "shared-page": (29, changed(data, (h+16, "Q", headers[0][3]+2048), (h+48, "Q", 1))),
        "page-budget": (30, changed(data, (h+56+40, "Q", 4094*PAGE+1))),
        "no-exec": (31, changed(data, (h+4, "I", 4))),
        "entry": (32, changed(data, (24, "Q", headers[1][3]+headers[1][6]))),
        "entry-data": (32, changed(data, (24, "Q", headers[2][3]))),
        "large-wx": (27, changed(data, (h+60,"I",7),(h+96,"Q",4094*PAGE))),
        "large-wrap": (23, changed(data, (h+72,"Q",2**64-4096),(h+96,"Q",4094*PAGE))),
        "large-bss": (30, changed(data, (h+96,"Q",4096*PAGE))),
        "large-file-wrap": (21, changed(data,(h+64,"Q",2**64-4096),(h+88,"Q",16777216),(h+96,"Q",16777216))),
        "module-limit": (33, data.ljust(16777217, b'\0')),
    }
    # Replace optional headers, keeping a fully executable control image.
    def special(tag, off=0, va=0x400000, n=8, m=16, align=8, twice=False):
        image = bytearray(data)
        for idx in ([stack, stack-56] if twice else [stack]):
            PH.pack_into(image, idx, tag, 4, off, va, 0, n, m, align)
        return bytes(image)

    # Extend only p_memsz. The 8-byte TLS template exists in the file
    # and has matching offsets, but lies entirely beyond this LOAD's p_filesz.
    _, _, off, va, _, size, _, _ = headers[0]
    tls_bss = special(7, off=off+size, va=va+size, m=8)
    tls_bss = changed(tls_bss, (table+40, "Q", size+8))
    relro = 0x6474e552
    bad.update({
        "unknown-flags": (28, changed(data, (h+4, "I", 13))),
        "frame-budget": (34, changed(data, (24, "Q", 0x600000), (h+16, "Q", 0x600000),
                                     (h+72, "Q", 0x800000), (h+96, "Q", 4094*PAGE))),
        "tls-duplicate": (19, special(7, twice=True)),
        "tls-size": (36, special(7, n=17)),
        "tls-file": (37, special(7, off=len(data))),
        "tls-offset-wrap": (37, special(7, off=2**64-1)),
        "tls-span": (38, special(7, va=0x3fdffff8)),
        "tls-wrap": (38, special(7, va=2**64-8)),
        "tls-kernel": (38, special(7, va=0x100000)),
        "tls-align": (39, special(7, align=3)),
        "tls-zero": (39, special(7, align=0)),
        "tls-align-limit": (39, special(7, align=8192)),
        "tls-mismatch": (39, special(7, off=1)),
        "tls-outside": (40, special(7, va=0x500000)),
        "tls-source": (40, special(7, off=8)),
        "tls-bss": (40, tls_bss),
        "tls-padding": (40, special(7, m=4096)),
        "relro-wrap": (41, special(relro, m=2**64-1)),
        "relro-duplicate": (42, special(relro, twice=True)),
        "relro-outside": (43, special(relro, va=0x500000)),
        "relro-not-writable": (43, special(relro)),
    })
    return bad


def expected_pages(data, arg, name="hello-static"):
    """Independent model of every byte at entry, including BSS and padding."""
    entry, table, headers = header(data)
    pages = {}
    phdr = None
    for tag, flags, off, va, _, size, mem, _ in headers:
        if tag != 1 or not mem:
            continue
        base = va & -PAGE
        content = (bytes(va-base) + data[off:off+size]).ljust((va-base+mem+4095)//PAGE*PAGE, b'\0')
        for pos in range(0, len(content), PAGE):
            bits = 5 | (flags & 2) | (0 if flags & 1 else NX)
            pages[base+pos] = (bits, content[pos:pos+PAGE])
        if off <= table and off+size >= table+56*len(headers):
            phdr = va + table - off
    if phdr is None:
        phdr = 0x3fe00000
        pages[phdr] = (NX | 5, data[table:table+56*len(headers)].ljust(PAGE, b'\0'))
    stack = bytearray(PAGE)
    for i in range(1, 16):
        pages[STACK-i*PAGE] = (NX | 7, bytes(PAGE))
    stack[-80:-80+len(name)] = name.encode()
    argv = [STACK+PAGE-80]
    if arg:
        stack[-8:-6] = b"42"
        argv.append(STACK+PAGE-8)
    words = [len(argv), *argv, 0, 0, 6, PAGE, 9, entry, 3, phdr, 5, len(headers), 4, 56,
             25, STACK+PAGE-96, 16, 0x07000001, 11, 1000, 12, 1000, 13, 1000, 14, 1000,
             23, 0, 17, 100, 31, argv[0], 0, 0]
    struct.pack_into("<"+"Q"*len(words), stack, PAGE-400, *words)
    pages[STACK] = (NX | 7, bytes(stack))
    return pages


def frame_count(pages):
    return 3 + len({va >> 21 for va in pages}) + len(pages)


def read_symbols(kernel):
    text = sp.check_output(["nm", kernel], text=True, timeout=5)
    return {name: int(addr, 16) for addr, _, name in map(str.split, text.splitlines())}


def msr_probes(kernel, sym):
    # Break on WRMSR itself. A branch skipping a write must not get credit
    # for reaching the next instruction with the expected operands.
    code = sp.check_output(["objdump", "-d", "--no-show-raw-insn", "--disassemble=app_run", kernel],
                           text=True, timeout=5)
    sites = re.findall(r"^\s*([0-9a-f]+):\s+wrmsr\b", code, re.M)
    expected = (
        (0xc0000081, "STAR", 0x0010000800000000),
        (0xc0000082, "LSTAR", sym["app_syscall"]),
        (0xc0000084, "FMASK", 0x47700),
        (0xc0000080, "EFER.SCE", 1),
    )
    script = r"""define check_msr
set $index = (unsigned int)$ecx
set $value = ((unsigned long)$edx << 32) | (unsigned int)$eax
"""
    for bit, (index, name, value) in enumerate(expected):
        actual = "($value & 1)" if name == "EFER.SCE" else "$value"
        script += rf"""if $index == {index:#x}
  if {actual} != {value:#x}
    printf "BAD expected {value:#x} got 0x%lx WRMSR {name}\n", {actual}
    disconnect
    quit
  end
  set $seen = $seen | {1 << bit}
  printf "MSR {name}=0x%016lx\n", {actual}
end
"""
    script += "end\ndefine require_msrs\n"
    for bit, (_, name, _) in enumerate(expected):
        script += rf"""if ($seen & {1 << bit}) == 0
  printf "BAD missing {name} write before user entry\n"
  disconnect
  quit
end
"""
    script += "end\n"
    for pc in sites:
        script += f"""hbreak *0x{pc}
commands
silent
check_msr
continue
end
"""
    return script


def observe(work, kernel, sym, inspect, bad_module=None):
    fixture = ""
    if bad_module is not None:
        fixture = f"""thbreak *{sym['avis_layout']}
continue
set $info = *(unsigned int*){sym['boot_info']}
set $mods = (unsigned int*)*(unsigned int*)($info+24)
set $mods[0] = {bad_module[0]}
set $mods[1] = {bad_module[1]}
"""
    # Arm shared iretq probes only at avis_load. Otherwise the debugger
    # also pauses the timed boot probes that precede the first module.
    script = rf"""set architecture i386:x86-64
set confirm off
set pagination off
target remote {work}/dbg
{fixture}thbreak *{sym["avis_load"]}
continue
{msr_probes(kernel, sym)}
set $seq = 0
set $n = 0
set $states = (unsigned char*){sym['page_state']}
hbreak *{sym['app_run']}
commands
silent
set $seen = 0
set $host_cr0 = $cr0
set $host_cr4 = $cr4
set $host_fs = $fs_base
{inspect.entry(work, sym) if callable(inspect) else ""}
set $host_mxcsr = $mxcsr
set $host_cw = $fctrl
set $i = 0
while $i < $n
  set $addr = ((unsigned long)$frames[$i]) << 12
  printf "OWN %lx %lx\n", $addr, $states[$addr >> 12]
  eval "monitor pmemsave 0x%lx 4096 \"{work}/own-%d\"", $addr, $seq
  set $seq = $seq + 1
  set $i = $i + 1
end
continue
end
hbreak *{sym['app_resume']}
commands
silent
require_msrs
set $f = (unsigned long*)$rsp
printf "RETURN %lx %lx %lx %lx %lx %lx %lx %lx\n", $rsp, $f[15], $f[17], $f[18], $f[19], $f[20], $f[21], $f[14]
continue
end
hbreak *{sym['avis_release']}
commands
silent
{inspect.release(work, sym) if callable(inspect) else ""}
if $mxcsr != $host_mxcsr || $fctrl != $host_cw
  printf "BAD MXCSR 0x%x -> 0x%x CW 0x%x -> 0x%x host FP at release\n", $host_mxcsr, $mxcsr, $host_cw, $fctrl
  disconnect
  quit
end
if $fs_base != $host_fs
  printf "BAD FS not restored at release\n"
  disconnect
  quit
end
if $cr0 != $host_cr0 || $cr4 != $host_cr4
  printf "BAD host control registers\n"
  disconnect
  quit
end
printf "RELEASE %lx\n", (unsigned long)$efer
if ((unsigned long)$efer & 1) != 0
  printf "BAD EFER.SCE not cleared at avis_release: 0x%lx\n", (unsigned long)$efer
  disconnect
  quit
end
continue
end
"""
    if callable(inspect):
        script += inspect(work, sym)
    elif inspect:
        script += frame_probes(work, kernel, sym)
    script += f"hbreak *{sym['idle']}\ncontinue\ndetach\n"
    path = work/"observe.gdb"
    path.write_text(script)
    output = sp.check_output(["gdb", "-nx", "-q", "-batch", kernel, "-x", path],
                             env=dict(os.environ, DEBUGINFOD_URLS="", LC_ALL="C"),
                             text=True, timeout=30 if callable(inspect) else 15)
    # On a bad write GDB disconnects with the guest still stopped. Let
    # run() terminate it without resuming user mode or waiting for idle.
    bad = re.search(r"^BAD (.+)$", output, re.M)
    if bad:
        raise Mismatch(bad[1])
    return output


def frame_probes(work, kernel, sym):
    code = sp.check_output(["objdump", "-d", "--disassemble=avis_release", kernel],
                           text=True, timeout=5)
    sites = re.findall(r"^\s*([0-9a-f]+):.*\bcallq?\s+\w+ <give_page_g>\s+([0-9a-f]+):", code, re.M)
    registers = ", ".join("$"+reg.lower() for reg in boot.GPRS[:-1])
    fmt = " ".join(["%lx"]*14)
    script = rf"""set $returning = 0
hbreak *{sym['app_window']}
commands
silent
if $rsi
  set $n = $rsi
  set $frames = (unsigned int*)$rdi
end
continue
end
hbreak *{sym['app_syscall']}
commands
silent
printf "CALL %lx %lx %lx %lx %lx %lx\n", $rax, $rdi, $rsi, $rdx, $eflags, $cr3
if $rax != 60 && $rax != 231
  set $returning = 1
  printf "BEFORE {fmt} %lx %lx %lx %lx %lx %lx\n", {registers}, $rcx, 35, $r11, $rsp, 27, $cr3
end
continue
end
hbreak *{sym['irq_resume']}
commands
silent
if $returning && *(unsigned long*)($rsp+8) == 35
  set $returning = 0
  set $u = (unsigned long*)$rsp
  printf "AFTER {fmt} %lx %lx %lx %lx %lx %lx %lx\n", {registers}, $u[0], $u[1], $u[2], $u[3], $u[4], $cr3, $rax
end
continue
end
"""
    for pc, after in sites:
        script += rf"""hbreak *0x{pc}
commands
silent
set $addr = $rdx
set $before = $states[$addr >> 12]
continue
end
hbreak *0x{after}
commands
silent
printf "FREE %lx %lx %lx %lx\n", $addr, $before, $states[$addr >> 12], $al
if $al == 1
  eval "monitor pmemsave 0x%lx 4096 \"{work}/free-%d\"", $addr, $seq
  set $seq = $seq + 1
end
continue
end
"""
    return script


def verify_tables(frames, pages, sym):
    """Walk all four levels. Reconstruct all 512 entries, guards included."""
    used = set()

    def walk(addr, shift, va):
        require(addr in frames and addr not in used, "unexpected or shared frame")
        used.add(addr)
        actual = struct.unpack("<512Q", frames[addr])
        for i, entry in enumerate(actual):
            here = va | i << shift
            if shift == 21 and i == 0:
                require(entry == sym["kernel_pt"] | 3, "kernel branch")
            elif shift == 12 and here in pages:
                flags, content = pages[here]
                phys = entry & 0x000ffffffffff000
                require(entry == phys | flags, f"PTE flags {flags:#x}")
                require(phys in frames and phys not in used, "private user page")
                used.add(phys)
                if here == STACK:
                    sample = frames[phys][-96:-80]
                    require(all(any(b) for b in (sample[:8], sample[8:])) and sample[:8] != sample[8:],
                            "AT_RANDOM sample")
                    content = content[:-96] + sample + content[-80:]
                require(frames[phys] == content, "ELF contents, zero fill or initial stack")
            elif shift > 12 and any(x >> shift == here >> shift for x in pages):
                require(entry & 4095 == 7, "table access")
                walk(entry & -4096, shift-9, here)
            else:
                require(entry == 0, "guard or unexpected mapping")

    walk(next(iter(frames)), 39, 0)
    require(used == frames.keys(), "orphan frame")


def audit(work, data, arg, sym, output, verbose):
    def rows(label):
        return [tuple(int(x, 16) for x in line.split())
                for line in re.findall("^"+label+" (.*)$", output, re.M)]

    own, freed, calls = rows("OWN"), rows("FREE"), rows("CALL")
    frames = rows("RETURN")
    initial = [row for row in frames if row[1] == 0]
    require(len(initial) == len(data), "missing initial frames")
    roots = []
    seq = 0
    for slot, path in enumerate(data):
        file = path.read_bytes()
        pages = expected_pages(file, arg, path.name)
        n = frame_count(pages)
        physical = {}
        for i in range(n):
            require(own and own[0][1] == 2, "missing frame or ownership")
            addr, _ = own.pop(0)
            require(0x200000 <= addr < (128 << 20) and addr % PAGE == 0, "invalid PFN")
            physical[addr] = (work/f"own-{seq}").read_bytes()
            seq += 1
        require(len(physical) == n, "duplicate frame")
        roots.append(next(iter(physical)))
        verify_tables(physical, pages, sym)
        ksp = sym['user_stacks'] + 16384*slot + 8192-176
        require(initial[slot] == (ksp, 0, header(file)[0], 35, 514, STACK+PAGE-400, 27, 0),
                "initial privilege frame")
        for addr in physical:
            require(freed[:2] == [(addr, 2, 1, 1), (addr, 1, 1, 0)], "release or second free")
            del freed[:2]
            require((work/f"free-{seq}").read_bytes() == bytes(PAGE), "release wipe")
            seq += 1
    require(not own and not freed, "extra frame event")
    require(all(not flags & 0x47700 for *_, flags, root in calls), "syscall entry flags")
    require(all(root in roots for *_, root in calls), "syscall CR3")
    before, after = rows("BEFORE"), rows("AFTER")
    require(len(before) == sum(call[0] not in (60, 231) for call in calls) and
            before == [r[:-1] for r in after], "GPRs or actual iretq frame")
    results = [r[-1] for r in after]
    require(results == [row[-1] for row in frames if row[1] == 256], "syscall return count or RAX")
    if verbose:
        releases = " ".join("0x"+v for v in re.findall(r"^RELEASE ([0-9a-f]+)$", output, re.M))
        print("WRMSR | per load + teardown | " + " ".join(re.findall(r"^MSR (.+)$", output, re.M))
              + f" release={releases}")
        print(f"frame audit | {seq//2} owned, wipe, reject second free | {seq//2} verified, "
              f"{len(results)} syscall returns matched")
    return calls, results


def run(qemu, kernel, files, arg=False, inspect=False, interrupt=False, bad_module=None, fs_arg=None):
    sym = read_symbols(kernel)
    cmdline = "avis-run 42" if arg else "avis-run"
    if fs_arg is not None:
        cmdline = "avis-run fs "+fs_arg
    with TemporaryDirectory(dir="/tmp") as tmp:
        work = Path(tmp)
        log, trace = work/"console", work/"trace"
        # Advance the PIT with guest instructions, independent of host load.
        cpu = boot.CPU + (",-sse3,-ssse3,-sse4.1,-sse4.2,-avx,-avx2,-xsave" if callable(inspect) else "")
        cmd = [qemu, "-machine", "pc-i440fx-11.1,accel=tcg", "-cpu", cpu, "-smp", "1",
               "-icount", "shift=5", "-m", "128M", "-nodefaults", "-display", "none",
               "-no-reboot", "-kernel", kernel,
               "-initrd", ",".join(map(str, files)), "-append", cmdline, "-serial", f"file:{log}",
               "-qmp", "stdio", "-d", "int,in_asm" if callable(inspect) else "int", "-D", str(trace),
               "-S", "-chardev", f"socket,id=dbg,path={work}/dbg,server=on,wait=off",
               "-gdb", "chardev:dbg"]
        signal.alarm(36 if callable(inspect) else 20)
        try:
            with sp.Popen(cmd, stdin=sp.PIPE, stdout=sp.PIPE, text=True) as vm:
                try:
                    require("QMP" in json.loads(vm.stdout.readline()), "missing monitor")
                    boot.monitor(vm, "qmp_capabilities")
                    observations = observe(work, kernel, sym, inspect, bad_module)
                    regs, rax = boot.wait_idle(vm, sym)
                    boot.check_return(regs, rax, sym, Mismatch)
                    read, low = boot.snapshot(vm, sym, work/"low.bin")
                    states = boot.state_image(vm,read,sym,work/"meta")[0]
                    boot.monitor(vm, "quit")
                    vm.wait(timeout=3)
                finally:
                    if vm.poll() is None:
                        vm.kill()
        finally:
            signal.alarm(0)
        idle_efer = re.search(r"\bEFER=([0-9a-fA-F]+)", regs)
        require(idle_efer and (int(idle_efer[1], 16) & 1) == 0, "EFER.SCE set at idle")
        require(not any(low[sym[name]] for name in ('irq_pending','goose_active','app_running')),
                "pending at idle")
        require(read(sym["pd"]+8) == 0 and not any(low[sym["scratch_pt"]:sym["scratch_pt"]+PAGE]),
                "supervisor window not closed")
        require(read(sym["pd"]+144*8) == 0 and not any(low[sym["module_pt"]:sym["module_pt"]+PAGE]),
                "module window not closed")
        require(not any(low[sym["host_fp"]:sym["host_fp"]+1024]), "FP image not wiped")
        require(re.search(r"^FS =0000 0{16} ", regs, re.M), "FS not restored")
        for slot in range(2):
            bottom = sym["user_stacks"] + 16384*slot
            require(not any(low[bottom:bottom+8192]), "kernel stack not wiped")
        require(2 not in states, "leaked frames")
        pieces = log.read_bytes().split(b"RECLAIM 14 ISOLATION OK\n", len(boot.CASES))
        require(len(pieces) == len(boot.CASES)+1, "missing boot")
        serial = pieces[-1]
        releases = [int(v, 16) for v in re.findall(r"^RELEASE ([0-9a-f]+)$", observations, re.M)]
        require(len(releases) == serial.count(b"APP BEGIN\n") and all((v & 1) == 0 for v in releases),
                "missing or dirty EFER.SCE at avis_release")
        events = list(boot.interrupt_log(trace))
        if interrupt:
            # Two holds in the baseline and two more inside the 257-byte write.
            hits = [e for e in events if e[:3] == (32, 0, 0)
                    and sym["hold_ticks"] <= e[3]["RIP"] < sym["preempt_probe"]]
            require(len(hits) >= 4, "no IRQ in write fixture")
        events = [e for e in events if e[2] == 3 and e[3]['RIP'] < TOP]
        observed = None
        if callable(inspect):
            observed = inspect.check(work, sym, observations, low)
        elif inspect:
            observed = audit(work, files, arg, sym, observations, kernel == "avis-kernel")
        return serial, events, observed, read(sym["app_deferred"])


def success(file, output=b"Merhaba", result="EXIT 0", arg=False):
    n = frame_count(expected_pages(file.read_bytes(), arg))
    return b"APP BEGIN\n" + output + f"\nAPP {result} REAP {n} OK\n".encode()


def reject(qemu, kernel, path, reason):
    msg = {7: " ET_DYN desteklenmiyor, dinamik yükleyici desteklenmiyor", 8: " ET_REL desteklenmiyor",
           16: " dinamik yükleyici desteklenmiyor"}.get(reason, "")
    expected = f"ELF REJECT {reason}{msg}\n".encode()
    # The next independent module must still run on this very boot.
    serial, _, _, _ = run(qemu, kernel, [path, HELLO])
    require(serial == expected + success(HELLO), f"{path.name} expected ELF REJECT {reason}")
    return serial.splitlines()[0].decode()


def compare(qemu, kernel, status):
    program = HIGH_EXIT if status == 170 else HELLO
    arg = status == 42
    args = ["hello-static"] + (["42"] if arg else [])
    linux = sp.run(args, executable=str(program), capture_output=True, timeout=3)
    require((linux.stdout, linux.stderr, linux.returncode) == (b"Merhaba", b"", status), "Linux reference")
    serial, _, (calls, results), _ = run(qemu, kernel, [program, program], arg, True)
    inputs = [rdi & 0xff for number, rdi, *_ in calls if number == 60]
    reported = [int(code) for code in re.findall(rb"\nAPP EXIT (\d+) REAP ", serial)]
    require([linux.returncode]*2 == inputs == reported,
            f"exit Linux={linux.returncode} RDI.low8={inputs} Avis={reported}")
    require(serial == 2*success(program, linux.stdout, f"EXIT {status}", arg), "Linux/Avis bytes or status")
    require([c[0] for c in calls] == [1, 60]*2 and [c[1] for c in calls] == [1, status]*2
            and results == [7, 7], "write/exit sequence")
    actual = serial.split(b"APP BEGIN\n")[1].split(b"\nAPP EXIT ")[0]
    label = "hello-static v1" if program == HELLO else program.name
    print(f"{label} | Linux {linux.stdout!r} {linux.stdout.hex()} exit={linux.returncode} "
          f"| Avis {actual!r} {actual.hex()} exit={reported[0]} x2 RDI.low8={inputs} | cmp=0")


def contract(qemu, kernel, inspect=True, interrupt=False):
    serial, _, observed, count = run(qemu, kernel, [CONTRACT, HELLO], inspect=inspect, interrupt=interrupt)
    require(serial == success(CONTRACT, CONSOLE)+success(HELLO), "syscall contract")
    if interrupt:
        require(count > 0, "missing deferred IRQ")
    if inspect:
        calls, results = observed
        signed = [v if v < 2**63 else v - 2**64 for v in results]
        require(signed == [4, *RESULTS, 7] and len(calls) == len(signed)+2, "actual RAX results")
        for name, expected, actual in zip(EXPECTED.values(), RESULTS, signed[1:-1], strict=True):
            print(f"syscall {name} | {expected} | {actual}")


def test(qemu, kernel):
    print("Denenen | Beklenen | Gözlenen")
    data = HELLO.read_bytes()
    require(data[:7] == b"\x7fELF\x02\x01\x01" and struct.unpack_from("<HH", data, 16) == (2, 62)
            and all(ph[0] not in (2, 3) for ph in header(data)[2]), "expected static x86-64 executable")
    print(f"hello-static v1 | ELF64 | {len(data)} bytes sha256={hashlib.sha256(data).hexdigest()}")
    for status in (0, 42, 170):
        compare(qemu, kernel, status)
    contract(qemu, kernel)
    print("contract | ABI, auxv, BSS, fd 1/2, split buffer | byte match, exit=0")
    for name in ("READ", "WRITE", "SPIN"):
        isolation(qemu, kernel, name)
    image_tests(qemu, kernel, data)


def isolation(qemu, kernel, name, prog=None):
    error = {"READ": 5, "WRITE": 7, "SPIN": 0}[name]
    file = Path(prog) if prog else BUILD / name
    vector = 32 if name == "SPIN" else 14
    fault = success(file, b"", f"FAULT {vector} {error}")
    if name == "SPIN":
        # The next module can take its own timer interrupts on the same CR3.
        serial, events, (calls, _), _ = run(qemu, kernel, [file], inspect=True)
        require(not calls, f"SPIN expected 0 syscalls got {len(calls)}")
        require(serial == fault, "SPIN standalone fault")
        ticks = sum(e[:3] == (32, 0, 3) for e in events)
        require(ticks == 100, f"SPIN expected 100 ticks got {ticks}")
        print(f"SPIN alone | 0 syscalls, 100 user timer interrupts | {len(calls)} syscalls, {ticks} ticks")
    serial, events, _, _ = run(qemu, kernel, [file, HELLO], inspect=name != "SPIN")
    require(serial == fault+success(HELLO), name+" isolation")
    hits = [e for e in events if e[:2] == (vector, error)]
    require(hits, name+" missing event")
    if vector == 14:
        require(len(hits) == 1 and hits[0][3]['CR2'] == (0x100000 if name == 'READ' else 0x8000),
                name+" fault evidence")
    print(f"{name} | {vector}/{error}, next exits 0 | {hits[0][0]}/{hits[0][1]}, Merhaba exit=0")


def image_tests(qemu, kernel, data):
    _, table, headers = header(data)
    stack = table + next(i for i, p in enumerate(headers) if p[0] == 0x6474e551)*56
    with TemporaryDirectory() as tmp:
        # No stack request, separate PHDR page, exact page budget.
        for label, file in [
                ("default-nx", changed(data, (stack, "I", 0))),
                ("unaligned", changed(data, (table+8, "Q", 1), (table+16, "Q", 0x400001),
                                      (table+32, "Q", headers[0][5]-1),
                                      (table+40, "Q", headers[0][6]-1))),
                ("phdr-copy", changed(data, (table, "I", 0))),
                ("limit64", changed(data, (table+112+40, "Q", 62*PAGE))),
                ("limit256", changed(data, (table+112+40, "Q", 254*PAGE))),
                ("limit-file", data.ljust(1048576, b"\0"))]:
            path = Path(tmp)/label
            path.write_bytes(file)
            serial, _, _, _ = run(qemu, kernel, [path], inspect=True)
            require(serial == success(path), label)
            print(f"{label} | Merhaba exit=0 | match, pages and reaping OK")
        # Observe the full-size image without a GDB stop per page.
        import guest
        path=Path(tmp)/'limit4096'
        path.write_bytes(changed(data,(table+112+40,"Q",4094*PAGE)).ljust(16<<20,b'\0'))
        # 3 roots, 8 LOAD directories, 1 heap PT, 1 stack PT and 16 stack pages.
        expected=b"APP BEGIN\nMerhaba\nAPP EXIT 0 REAP 4125 OK\n"
        require(guest.run(qemu,kernel,[path,path],"avis-run",shift=0,fd=1)==2*expected,"limit4096")
        print("16 MiB module and 4096 LOAD pages, exact release")
        for name, (reason, content) in malformed(data).items():
            path = Path(tmp)/(name+".elf")
            path.write_bytes(content)
            actual = reject(qemu, kernel, path, reason)
            print(f"{path.name} | ELF REJECT {reason} | {actual} + next OK", flush=True)


def timeout(*_):
    raise SystemExit("QEMU application timeout")


if __name__ == "__main__":
    signal.signal(signal.SIGALRM, timeout)
    parser = argparse.ArgumentParser()
    parser.add_argument("qemu")
    parser.add_argument("kernel")
    args = parser.parse_args()
    test(args.qemu, args.kernel)
