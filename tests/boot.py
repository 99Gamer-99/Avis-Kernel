"""Check COM1, QMP memory and the CPU at actual call boundaries in QEMU."""
import argparse
import json
import os
from pathlib import Path
import re
import signal
import struct
import sys
import subprocess
from tempfile import TemporaryDirectory
import time

# Message, vector, error, CR2 (for PF), instruction in the copied stub.
# The fetch fault RIP is the inaccessible target itself.
CASES = (
    ("PF A WRITE RX STOP", 14, 7, 0x40000000, "user_fault"),
    ("PF A KERNEL WRITE STOP", 14, 7, "page_state", "user_write_kernel"),
    ("PF A KERNEL READ STOP", 14, 5, "page_state", "user_read_kernel"),
    ("PF A NX DATA STOP", 14, 21, 0x40001008, None),
    ("PF A GUARD LOW STOP", 14, 6, 0x40002ff8, "user_low"),
    ("PF A GUARD HIGH STOP", 14, 6, 0x40004000, "user_high"),
    ("PF A NX STACK STOP", 14, 21, 0x40003000, None),
    ("GP A CLI STOP", 13, 0, None, "user_cli"),
)
CPU = "qemu64,+rdrand,+smep,+smap"
GPRS = "R15 R14 R13 R12 R11 R10 R9 R8 RBP RDI RSI RDX RCX RBX RAX".split()

# Low to high offsets in the frame pushed by context_switch.
FRAME_REGS = ("R15", "R14", "R13", "R12", "RBP", "RBX")


def monitor(vm, command, **args):
    request = {"execute": command, "arguments": args}
    print(json.dumps(request), file=vm.stdin, flush=True)
    for line in vm.stdout:
        message = json.loads(line)
        if "error" in message:
            raise SystemExit(message["error"])
        if "return" in message:
            return message["return"]
    raise SystemExit("QEMU stopped before the kernel reached idle")


def hmp(vm, command):
    return monitor(vm, "human-monitor-command", **{"command-line": command})


def snapshot(vm, symbols, path):
    # Capture the stacks at idle. The complete CPU log is read after QEMU exits.
    start, end = symbols["load_end"], symbols["bss_end"]
    if not 0 < start < end <= 0x200000:
        raise SystemExit("Invalid QEMU snapshot bounds")
    monitor(vm, "pmemsave", val=0, size=0x200000, filename=str(path))
    data = path.read_bytes()
    if len(data) != 0x200000:
        raise SystemExit("Incomplete QEMU memory snapshot")

    def read_word(address):
        if not start <= address <= end - 8:
            raise SystemExit(f"Address outside QEMU snapshot: {address:#x}")
        return struct.unpack_from("<Q", data, address)[0]

    return read_word, data


def physical(vm, path, addr, size):
    monitor(vm, "pmemsave", val=addr, size=size, filename=str(path))
    data = path.read_bytes()
    if len(data) != size:
        raise SystemExit("Short physical snapshot")
    return data


def state_image(vm, read, symbols, path):
    count = read(symbols["page_count"])
    if not 512 < count <= 1 << 28:
        raise SystemExit("Invalid PFN capacity")
    pages = (count+4095)//4096
    tables = (pages+511)//512
    # The first PDE points just past the bitmap to its first page table.
    start = (read(symbols["pd"]+128) & 0x000ffffffffff000) - pages*4096
    if start < 0x200000:
        raise SystemExit("Low PFN storage")
    pt = physical(vm,path,start+pages*4096,tables*4096)
    entries = {}
    for i in range(tables):
        addr = symbols["pd"]+128+8*i
        entries[addr] = (start+(pages+i)*4096) | (1<<63) | 3
        if read(addr) & ~0x60 != entries[addr]:
            raise SystemExit("Metadata PDE")
    for i,(val,) in enumerate(struct.iter_unpack("<Q",pt)):
        want = (start+i*4096) | (1<<63) | 3 if i < pages else 0
        if (val & ~0x60 if want else val) != want:
            raise SystemExit("Metadata PTE")
    return physical(vm,path,start,count), start//4096, pages+tables, entries


def check_map(data, symbols, ram, module, layout):
    """Independent, including the hole below 4 GiB and remapped high RAM."""
    states, base, used, entries = layout
    info, = struct.unpack_from("<Q", data, symbols["boot_info"])
    length, pos = struct.unpack_from("<II", data, info + 44)
    end = pos + length
    ranges = []
    while pos < end:
        size, start, count, kind = struct.unpack_from("<IQQI", data, pos)
        if size < 20 or pos + size + 4 > end or not count or start+count >= 1<<64:
            raise SystemExit("Invalid Multiboot record")
        ranges.append((kind,start,start+count))
        pos += size + 4
    limit = max(b for k,a,b in ranges if k == 1)//4096
    if limit != len(states):
        raise SystemExit("Wrong PFN capacity")
    free = bytearray(limit)
    for k,a,b in sorted(ranges, key=lambda r: r[0] != 1):
        lo,hi = ((a+4095)//4096,b//4096) if k==1 else (a//4096,(b+4095)//4096)
        hi = min(hi,limit)
        if lo < hi:
            free[lo:hi] = bytes([k==1])*(hi-lo)
    nmods, mods = struct.unpack_from("<II", data, info + 20)
    if nmods != int(module) or not (ram-1)*256 <= free.count(1) <= ram*256:
        raise SystemExit("Unexpected Multiboot module or RAM size")
    free[:512] = bytes(512)
    for i in range(nmods):
        lo, hi = struct.unpack_from("<II", data, mods + i * 16)
        if hi-lo != 0x200000 or hi <= 0x200000:
            raise SystemExit("Test module does not cross the reservation boundary")
        first,last = lo//4096,(hi+4095)//4096
        free[first:last] = bytes(last-first)
    if free[base:base+used] != bytes([1])*used:
        raise SystemExit("PFN storage overlaps reserved RAM")
    free[base:base+used] = bytes(used)
    if free != states:
        p = next(i for i in range(limit) if free[i]!=states[i])
        raise SystemExit(f"PFN {p:#x}: unexpected state {states[p]}")
    first = 1<<20 if ram >= 4096 else 512
    frames = []
    for _ in range(14):
        first = free.index(1,first)
        frames.append(first*4096)
        first += 1
    count = free.count(1)
    print(f"QEMU: {ram} MiB, {nmods} modules, {count} free frames match Multiboot, "
          f"metadata {used} pages, trials from {frames[0]:#x}")
    return count,frames,entries


def check_public_log(serial):
    # Never echo arbitrary guest payloads, even on a failed test. The strict
    # sequence check additionally binds the only variable field to the map.
    fixed = {b"AVIS", b"FINAL A=5 B=5 CANARY OK", b"IRET OK MASKED 0",
             b"BUSY EXIT", b"DEFER 2 -> A", b"CANARY FAIL A", b"CANARY FAIL B",
             b"INVALID MAP", b"INVALID PAGE", b"USER A 42", b"USER B 1",
             b"USER B 2 EXIT", b"RECLAIM 14 ISOLATION OK", b"UNEXPECTED USER FAULT",
             b"USER STATE FAIL"} | {case[0].encode() for case in CASES}
    variable = rb"[AB]=[1-5]|IRQ [1-4]|PREEMPT [AB][1-3]|PAGES [1-9][0-9]{0,8} EXHAUST REUSE OK"
    if (len(serial) > 1024 or (serial and not serial.endswith(b"\n")) or
            any(line not in fixed and not re.fullmatch(variable, line)
                for line in serial.split(b"\n")[:-1])):
        raise SystemExit("Unexpected COM1 sequence: non-public output withheld")


def boot_prefix():
    expected = ["AVIS"]
    for n in range(1, 6):
        expected.extend([f"A={n}", f"B={n}"])
    expected.append("FINAL A=5 B=5 CANARY OK")
    expected.extend(["IRQ 1", "IRQ 2", "IRQ 3", "IRQ 4", "IRET OK MASKED 0"])
    return expected + ["BUSY EXIT", "DEFER 2 -> A"]


def check_tasks(read_word, pool, serial, pages):
    # An exact sequence also rejects skips, duplicate lines and extra output.
    expected = boot_prefix()
    expected.extend(["PREEMPT A1", "PREEMPT B1",
                     "PREEMPT A2", "PREEMPT B2", "PREEMPT A3", "PREEMPT B3"])
    expected.append(f"PAGES {pages} EXHAUST REUSE OK")
    for message, *_ in CASES:
        expected.extend(["USER A 42", "USER B 1", message,
                         "USER B 2 EXIT", "RECLAIM 14 ISOLATION OK"])
    for slot, task in enumerate("AB"):
        base = pool + slot * 16384
        guard = read_word(base)
        target = (0xA5 + slot) * 0x0101010101010101
        if guard != target:
            raise SystemExit(f"Canary {task} at {base:#x}: {guard:#018x}, expected {target:#018x}")
    if serial != ("\n".join(expected) + "\n").encode():
        raise SystemExit(f"Unexpected COM1 sequence: {serial!r}")
    for slot, task in enumerate("AB"):
        top = pool + slot * 16384 + 8192
        if read_word(top - 16) != 5:
            raise SystemExit(f"Bad stack counter for task {task}")
    print("QEMU: A/B stack counters and both 8-byte canaries OK")


def check_restores(switches, returns):
    # At entry, RSP already includes the return address. Six pushes follow.
    # The first dispatch of each task lands at .Lstep, not after a call.
    if len(returns) != len(switches) - 2:
        raise SystemExit(f"Incomplete context_switch trace: {len(returns)} returns")
    saved = {}
    for i, outgoing in enumerate(switches):
        frame = outgoing["RSP"] - 48
        if frame in saved:
            raise SystemExit(f"Switch {i+1}: overwriting suspended frame {frame:#x}")
        saved[frame] = outgoing
        if i < 2:
            continue
        target = outgoing["RSI"]
        prior = saved.pop(target, None)
        restored = returns[i - 2]
        if prior is None or restored["RSP"] != target + 56:
            raise SystemExit(f"Switch {i+1}: invalid return stack for frame {target:#x}")
        for reg in FRAME_REGS:
            if restored[reg] != prior[reg]:
                raise SystemExit(f"Switch {i+1}: {reg}={restored[reg]:#x}, saved {prior[reg]:#x}")
    return saved


def check_final_frames(read_word, initial, saved, returns, abi):
    # The two frames never popped are still in guest memory. Use the address
    # passed to context_init, independent of the final frame's R13 contents.
    resume_pc = {regs["RSP"] - 56: regs["RIP"] for regs in returns}
    for task, init in zip("AB", initial):
        top = init["RDI"] + 8192
        # ABI tasks call context_switch one stack level deeper than .Lstep.
        frame = top - (88 if abi else 72)
        outgoing = saved.pop(frame, None)
        if (outgoing is None or outgoing["RDI"] != init["RCX"] or
                read_word(init["RCX"]) != frame or frame % 16 != 8):
            raise SystemExit(f"Bad saved RSP for task {task}")
        for index, reg in enumerate(FRAME_REGS):
            value = read_word(frame + 8 * index)
            if value != outgoing[reg]:
                raise SystemExit(f"task {task} final frame: {reg}={value:#x}, expected {outgoing[reg]:#x}")
        # Each task yields through the same call site on all five rounds.
        pc = read_word(frame + 48)
        if pc != resume_pc.get(frame):
            raise SystemExit(f"task {task} final frame: RIP={pc:#x}, wrong return address")
    if saved:
        raise SystemExit("Unexpected outstanding context_switch frames")
    print("QEMU: A/B final frames match switch entries (RSP, six registers, return PC) OK")


def read_trace(trace, entries, return_pcs):
    # With TCG chaining disabled each call starts a logged translation block.
    calls = {name: [] for name in entries.values()}
    returns = []
    previous = None
    for block in re.split(r"(?=^RAX=)", trace.read_text(), flags=re.M):
        if "CS64" not in block:
            continue
        regs = {key: int(value, 16) for key, value in
                re.findall(r"\b(R\w\w?)\s*=([0-9a-fA-F]{16})", block)}
        # TCG can log the same block again before the CPU makes progress.
        # Keep every distinct snapshot and still require exact call counts.
        if regs == previous:
            continue
        previous = regs
        if regs.get("RIP") in return_pcs:
            returns.append(regs)
            continue
        name = entries.get(regs.get("RIP"))
        if name is None:
            continue
        sp = regs["RSP"]
        if sp % 16 != 8:
            raise SystemExit(f"{name} entry: RSP={sp:#x}, RSP%16={sp % 16}, expected 8")
        calls[name].append(regs)

    # Each production dispatch (and each ABI test's first dispatch) restores
    # the complete frame built by context_init before calling avis_step.
    for i, regs in enumerate(calls["avis_step"]):
        slot = i % 2
        if slot >= len(calls["context_init"]):
            raise SystemExit("Missing context_init for task " + "AB"[slot])
        init = calls["context_init"][slot]
        frame = {"RBX": 8192, "RBP": 0, "R12": slot, "R13": init["RCX"],
                 "R14": init["R8"], "R15": init["RDI"], "RSP": init["RDI"] + 8192 - 24}
        for reg, value in frame.items():
            if regs[reg] != value:
                raise SystemExit(f"task {'AB'[slot]} dispatch {i // 2 + 1}: "
                                 f"{reg}={regs[reg]:#x}, expected {value:#x}")
    return calls, returns


def check_entries(calls, returns, abi, byte_count, read_word, last_tick):
    resumes = calls.pop("irq_resume", [])
    # Missing or partial traces must not turn an alignment check into a no-op.
    transitions = 4 * len(CASES)
    expected = {"context_init": 2, "context_switch": 15 if abi else 11,
                "avis_step": 2 if abi else 10, "serial_write": byte_count,
                "serial_write_str": 3, "avis_irq": last_tick + 8 * len(CASES),
                "timer_gate": 4, "record_frame": 6, "seed_irq": 2,
                "vm_pages": 6 * len(CASES), "vm_enter": transitions, "vm_leave": transitions,
                "user_dispatch": transitions, "avis_reap": transitions}
    for name, records in calls.items():
        count = expected.get(name, 1)
        if len(records) != count:
            raise SystemExit(f"{name}: saw {len(records)} entries, expected {count}")
    saved = check_restores(calls["context_switch"], returns)
    check_final_frames(read_word, calls["context_init"], saved, returns, abi)
    print(f"QEMU: RSP%16=8 at {sum(map(len, calls.values()))} entries "
          f"({byte_count} serial_write), {len(calls['context_switch'])} switches "
          f"(2 initial frames, {len(returns)} restores) OK")
    return resumes


def interrupt_log(trace):
    """Read CPU state *before* delivery, independently of the guest's handler."""
    text = trace.read_text()
    for event in re.finditer(r"^ *\d+: v=(\w+) e=(\w+) i=\d cpl=(\d) IP=.*$", text, re.M):
        end = text.find("\nEFER=", event.end())
        if end < 0:
            raise SystemExit("Truncated interrupt log")
        block = text[event.end():end + 22]
        regs = {key: int(value, 16) for key, value in
                re.findall(r"\b(R\w\w?|CR\d|EFER)\s*=([0-9a-fA-F]+)", block)}
        vector, err, cpl = event.groups()
        yield int(vector, 16), int(err, 16), int(cpl), regs


def page_observers(work, symbols, code):
    """Save physical memory while the guest is stopped, before any reuse."""
    def body(name):
        _, marker, tail = code.partition(f" <{name}>:\n")
        if not marker:
            raise SystemExit(f"Missing observation site for {name}")
        return tail.split("\n\n", 1)[0]

    # Preserve the ABI arguments at entry. At RET the temporary virtual
    # mapping is already gone, so read the physical frames via QEMU.
    returns = re.findall(r"^\s*([0-9a-f]+):\s+retq?\b", body("vm_pages"), re.M)
    if len(returns) != 1:
        raise SystemExit("Expected a single vm_pages return")
    script = rf"""set $states = (unsigned char*){symbols['page_state']}
set $seq = 0
hbreak *{symbols['vm_pages']}
commands
silent
set $trial = $rcx
set $slot = $rdi
set $op = $rdx
set $pages = (unsigned long*)$rsi
continue
end
hbreak *0x{returns[0]}
commands
silent
if $op == 0 && $eax == 0
  set $i = 0
  while $i < 7
    set $phys = $pages[$i]
    printf "CREATE %lx %lx %lx %lx %lx\n", $seq, $trial, $slot, $phys, $states[$phys >> 12]
    eval "monitor pmemsave 0x%lx 4096 \"{work}/page-%d\"", $phys, $seq
    set $seq = $seq + 1
    set $i = $i + 1
  end
end
continue
end
"""
    # Only watch reaping, not the allocator exhaustion test. Capture RDX
    # before the call and the actual state and return value immediately after.
    for call, resume in re.findall(r"^\s*([0-9a-f]+):\s+callq?\s+\w+ <give_page_g>\s+"
                                   r"([0-9a-f]+):", body("avis_reap"), re.M):
        script += rf"""hbreak *0x{call}
commands
silent
set $phys = $rdx
set $before = $states[$phys >> 12]
continue
end
hbreak *0x{resume}
commands
silent
printf "GIVE %lx %lx %lx %lx %lx %lx %lx\n", $seq, $trial, $slot, $phys, $before, $states[$phys >> 12], $al
if $al == 1
  eval "monitor pmemsave 0x%lx 4096 \"{work}/page-%d\"", $phys, $seq
end
set $seq = $seq + 1
continue
end
"""
    return script


def observe_returns(work, symbols, code, ram):
    """Stop on the actual instruction, even if code is inserted after irq_resume."""
    def site(pattern):
        matches = re.findall(pattern, code, re.M)
        if len(matches) != 1:
            raise SystemExit(f"Expected one observation point for {pattern}")
        return int(matches[0], 16)

    iret = site(r"^\s*([0-9a-f]+):\s+iretq\b")
    dispatch = site(r"^\s*([0-9a-f]+):\s+int\s+\$0x30\b")
    # The PIT polling loop executes LOOP only when the counter reloads.
    reload_pc = site(r"^\s*([0-9a-f]+):\s+loop\s+[0-9a-f]+ <irq_probe\+[^>]+>\n"
                     r"\s*[0-9a-f]+:\s+cli\b")
    formats = " ".join(["%lx"] * len(GPRS))
    registers = ", ".join("$" + reg.lower() for reg in GPRS)
    script = work / "observe.gdb"
    script.write_text(f"""set architecture i386:x86-64
set pagination off
set confirm off
target remote {work}/debug.sock
set $ticks = (unsigned long*){symbols['irq_ticks']}
set $pending = (unsigned char*){symbols['irq_pending']}
set $active = (unsigned char*){symbols['goose_active']}
hbreak *{reload_pc}
commands
silent
printf "MASK %lx %ld %ld\\n", $eflags, *$ticks, $rcx
monitor info pic
continue
end
hbreak *{dispatch}
commands
silent
printf "DISPATCH %d %d\\n", *$pending, *$active
continue
end
hbreak *{iret}
commands
silent
set $p = (unsigned long*)$rsp
printf "IRET %lx %lx %lx %lx %lx %lx %lx %d %d {formats}\\n", $rsp, $p[0], $p[1], $p[2], $p[3], $p[4], *$ticks, *$pending, *$active, {registers}
continue
end
{page_observers(work, symbols, code)}hbreak *{symbols['idle']}
continue
detach
""")
    try:
        proc = subprocess.run(["gdb", "-nx", "-q", "-batch", "-x", str(script)],
                              env=dict(os.environ, DEBUGINFOD_URLS="", LC_ALL="C"),
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=6 if ram <= 512 else 30)
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise SystemExit(f"Cannot inspect interrupt returns with GDB: {exc}") from None
    if proc.returncode:
        raise SystemExit(f"GDB interrupt trace failed:\n{proc.stdout[-800:]}")
    return proc.stdout


def check_observations(output, resumes, ticks):
    samples = re.findall(r"^MASK ([0-9a-f]+) (\d+) (\d+)$", output, re.M)
    masks = [(int(flags, 16) >> 9 & 1, int(n), int(rcx)) for flags, n, rcx in samples]
    if masks != [(1, 4, 2), (1, 4, 1)]:
        raise SystemExit(f"PIC mask: expected IF=1 and ticks=4, got (IF,ticks,RCX)={masks}")
    if len(re.findall(r"^pic0:.*\bimr=ff\b", output, re.M)) != 2:
        raise SystemExit("IRQ0 not masked at both PIT reloads")
    records = []
    for row in re.findall(r"^IRET (.*)", output, re.M):
        record = tuple(int(v, 16) for v in row.split())
        # The debugger can stop twice before one instruction runs. Include
        # the tick so even identical consecutive PIT frames stay distinct.
        if not records or record != records[-1]:
            records.append(record)
    if len(records) != len(resumes) or len(records) != len(ticks):
        raise SystemExit(f"Unexpected iretq count: GDB={len(records)} CPU={len(resumes)} expected={len(ticks)}")
    for i, (record, ret) in enumerate(zip(records, resumes)):
        if len(record) != 9 + len(GPRS) or record[0] != ret["RSP"] or record[6] != ticks[i]:
            raise SystemExit(f"iretq {i}: wrong frame address or tick")
        # Only the two interrupts during avis_busy may return with a pending request.
        expected = int(i in (5, 6))
        if record[7:9] != (expected, expected):
            raise SystemExit(f"iretq {i}: bad irq_pending/goose_active {record[7:9]}")
        # TCG observes the resume label. GDB checks the actual instruction
        # even if a mutation added code after that label.
        for reg, value in zip(GPRS, record[9:]):
            if value != ret[reg]:
                raise SystemExit(f"iretq {i}: changed {reg} after irq_resume")
    return [record[1:6] for record in records]


def check_retry(cpu, tick, live, resumes):
    # INT3 and INT 48 precede the timer returns. IRQ n returns at index n+1.
    retry = (cpu["RIP"], 8, cpu["RFL"] | (1 << 16), cpu["RSP"], 16)
    ret = resumes[tick + 1]
    if (live[tick + 1] != retry or ret["RSP"] != cpu["RSP"] - 40 or
            any(ret[r] != cpu[r] for r in GPRS)):
        raise SystemExit(f"IRQ {tick}: retry changed the interrupted frame")


def check_irq_stop(args, symbols, read_word, events, calls, output, serial):
    # A common 0xe120 signature cannot distinguish an early, late or unrelated stop.
    ticks = read_word(symbols["irq_ticks"])
    hardware = sum(e[:3] == (32, 0, 0) for e in events)
    expected = 8
    if args.pending_irq:
        expected = 7  # Retry removed at the first A dispatch.
    elif args.pending_all:
        expected = 9  # Retry not rearmed on the handoff to B.
    if ticks != expected or hardware != expected:
        raise SystemExit(f"IRQ stop expected {expected} ticks, got irq_ticks={ticks} hardware={hardware}")
    vectors = [3] + [32] * 6 + [48] + [32] * (expected - 6)
    prefix = boot_prefix() + (["PREEMPT A1"] if args.pending_all else [])
    if ([e[:3] for e in events] != [(v, 0, 0) for v in vectors] or
            [r["RCX"] for r in calls["avis_irq"]] != [*range(5), *range(6, expected + 1)] or
            serial != ("\n".join(prefix) + "\n").encode() or
            len(calls["record_frame"]) != int(args.pending_all)):
        raise SystemExit("Unexpected IRQ stop sequence or slice count")
    resumes = calls["irq_resume"]
    live = check_observations(output, resumes, [*range(7), *range(6, expected)])
    for tick, (_, _, _, cpu) in enumerate(events[8:], 7):
        slot = int(args.pending_all and tick == 9)
        top = symbols["irq_stacks"] + 16384 * slot + 8192
        if (cpu["RSP"] != top or cpu["R15"] != 0xa0 + slot or
                not symbols["irq_thread"] <= cpu["RIP"] < symbols["irq_thread_end"]):
            raise SystemExit(f"IRQ {tick}: wrong interrupted task at stop")
        if args.pending_all and tick == 8:
            if not cpu["R12"] or cpu["R12"] - cpu["R13"] not in (0, 1):
                raise SystemExit("Expected A1 to advance before B")
        elif (args.pending_irq or args.pending_all) and cpu["RIP"] != symbols["irq_thread"]:
            raise SystemExit(f"IRQ {tick}: expected interrupt at the first instruction")
        elif cpu["R12"] or cpu["R13"]:
            raise SystemExit(f"IRQ {tick}: expected zero progress")
        elif tick < expected:
            check_retry(cpu, tick, live, resumes)
    if args.pending_all:
        raise SystemExit("IRQ 9 stopped at B entry after A1")
    if args.pending_irq:
        raise SystemExit("IRQ 7 stopped at A entry")
    if any(read_word(symbols["irq_history"] + offset) for offset in range(0, 6 * 176, 8)):
        raise SystemExit("Stalled task recorded a productive slice")
    print("Stalled A: IRQ 7 retried, IRQ 8 halted, irq_ticks=8 hardware=8, 0 slices")
    if not args.stalled_irq:
        raise SystemExit("Unexpected stalled irq_thread")


def check_preemption(calls, resumes, symbols, read_word, events, output, last_tick):
    # One breakpoint, four probe IRQs, two deferred IRQs, one software
    # dispatch, six preemptions. Deferred IRQs never enter Goose.
    ticks = [r["RCX"] for r in calls["avis_irq"]]
    irqs = [r for vector, err, cpl, r in events if (vector, err, cpl) == (32, 0, 0)]
    if (ticks != [*range(5), *range(6, last_tick + 1)] + [last_tick] * (8 * len(CASES)) or
            len(resumes) != last_tick + 2 + 8 * len(CASES) or len(irqs) != last_tick or
            read_word(symbols["irq_ticks"]) != last_tick):
        raise SystemExit(f"Unexpected IRQ sequence: {ticks}, {len(resumes)} returns")
    returns = [*range(7), *range(6, last_tick + 1)] + [last_tick] * (8 * len(CASES))
    live = check_observations(output, resumes, returns)
    print("QEMU: IRQ0 masked, IF=1 at both reloads, pending=1 twice then 0 at INT 48 and idle")
    regs = GPRS
    fields = ("RIP", "CS", "RFLAGS", "RSP", "SS")
    for i, cpu in enumerate(irqs[:6]):
        expected = (cpu["RIP"], 8, cpu["RFL"] | (1 << 16), cpu["RSP"], 16)
        if live[i + 1] != expected:
            raise SystemExit(f"IRQ {i+1}: iretq frame differs from interrupted CPU")
    # The first 0, 1 or 6 dispatches have an extra interrupt before execution.
    # Each entry index is also the number of the first IRQ of that slice.
    retries = last_tick - 12
    entries = [7 + i + min(i, retries) for i in range(6)]
    counts = [0, 0]
    for i, entry in enumerate(entries):
        slot = i % 2
        base = symbols["irq_stacks"] + 16384 * slot
        if i < retries:
            early = irqs[entry - 1]
            start = (early["RIP"], 8, early["RFL"], early["RSP"], 16)
            if (live[entry] != start or early["RSP"] != base + 8192 or
                    resumes[entry]["RSP"] != early["RSP"] - 40 or
                    early["R15"] != 0xa0 + slot or early["R12"] != counts[slot] or
                    any(resumes[entry][r] != early[r] for r in regs)):
                raise SystemExit(f"IRQ {entry}: did not interrupt the dispatched frame immediately")
            if i < 2 and (start != (symbols["irq_thread"], 8, 0x202, base + 8192, 16) or
                          any(early[r] for r in regs if r != "R15")):
                raise SystemExit(f"IRQ {entry}: incorrect initial frame")
            check_retry(early, entry, live, resumes)
        hist = symbols["irq_history"] + 176 * i
        frame = [read_word(hist + k * 8) for k in range(22)]
        cpu = irqs[entry] if i < retries else irqs[entry - 1]
        # TCG sets RF in the pushed image on external interrupt delivery.
        pushed_flags = cpu["RFL"] | (1 << 16)
        if ([cpu[r] for r in regs] != frame[:15] or cpu["RIP"] != frame[17] or
                pushed_flags != frame[19] or cpu["RSP"] != frame[20]):
            raise SystemExit(f"IRQ {i}: saved state differs from interrupted CPU")
        if (read_word(base) != 0x5a5a or frame[0] != 0xa0 + slot or
                frame[15:17] != [32, 0] or frame[18] != 8 or not frame[19] & 512 or
                frame[20] != base + 8192 or frame[21] != 16 or
                not symbols["irq_thread"] <= frame[17] < symbols["irq_thread_end"] or
                not counts[slot] < frame[3] or frame[3] - frame[2] not in (0, 1)):
            raise SystemExit(f"Invalid interrupted frame {i}: {frame}")
        counts[slot] = frame[3]
        if i < 4:
            # The peer must run first. Inspect the real CPU just before iretq.
            index = entries[i + 2]
            ret = resumes[index]
            if ret["RSP"] != base + 8192 - 40 or [ret[r] for r in regs] != frame[:15]:
                raise SystemExit(f"Damaged IRQ restore {i}")
            for name, actual, saved in zip(fields, live[index], frame[17:]):
                if actual != saved:
                    raise SystemExit(f"IRQ {'AB'[slot]} iretq {name}={actual:#x}, saved {saved:#x}")
        else:
            # The last two suspended stacks will never execute another iretq.
            addr = base + 8192 - 176
            for j, saved in enumerate(frame):
                if read_word(addr + 8 * j) != saved:
                    raise SystemExit(f"IRQ {'AB'[slot]} final frame mismatch at +{8*j}")
        print(f"IRQ {'AB'[slot]} R12={frame[3]} "
              + ("15 GPRs + RIP/CS/RFLAGS/RSP/SS restored after peer" if i < 4 else "final slice"))
    if retries == 1:
        print("IRQ 7 at A entry, R12=R13=0, same frame restored, 13 ticks")
    elif retries == 6:
        print("IRQ retries 7,9,11,13,15,17 | A1 B1 A2 B2 A3 B3 | 18 ticks")
    return live


def user_entries(symbols, pages):
    _, pdpt, pd, pt, code, data, stack = pages
    nx = 1 << 63
    return {0: pdpt | 7, 512: symbols["pd"] | 3, 513: pd | 7, 1024: pt | 7,
            1536: code | 5, 1537: data | nx | 7, 1539: stack | nx | 7}


def check_page_history(work, output, symbols, frames):
    """Bind each image to the expected owner and independently derived PFN."""
    rows = re.findall(r"^(CREATE|GIVE) (.*)$", output, re.M)
    if len(rows) != len(CASES) * 14 * 3:
        raise SystemExit(f"Incomplete page history: {len(rows)} observations")
    records = enumerate(rows)

    def sample(action, trial, slot, addr, *states):
        seq, (kind, line) = next(records)
        if kind != action or tuple(int(v, 16) for v in line.split()) != (seq, trial, slot, addr, *states):
            raise SystemExit(f"Unexpected {action} owner or allocator state at event {seq}")
        if action == "GIVE" and states[-1] == 0:
            return
        path = work / f"page-{seq}"
        if not path.is_file() or path.stat().st_size != 4096:
            raise SystemExit(f"Missing physical page sample at event {seq}")
        return path.read_bytes()

    # The state byte is 2 (in use) before a release and 1 (free) after it.
    # A repeat must return false without changing the state.
    dirty = []
    for trial in range(len(CASES)):
        for slot, task in enumerate("AB"):
            pages = frames[slot * 7:(slot + 1) * 7]
            image = [sample("CREATE", trial, slot, addr, 2) for addr in pages]
            expected = user_entries(symbols, pages)
            # No CPU access to these tables yet. All unused entries, including
            # the two guard slots, must still be exactly zero.
            for index, entry in enumerate(struct.unpack("<2048Q", b"".join(image[:4]))):
                if entry != expected.get(index, 0):
                    field = {1538: "low guard", 1540: "high guard"}.get(index, f"entry {index}")
                    raise SystemExit(f"Pair {trial+1} {task}: bad {field} at creation")
            if image[5:] != [bytes(4096)] * 2:
                raise SystemExit(f"Pair {trial+1} {task}: dirty initial data or stack")
        for slot, task in enumerate("AB"):
            for index, addr in enumerate(frames[slot * 7:(slot + 1) * 7]):
                page = sample("GIVE", trial, slot, addr, 2, 1, 1)
                if page != bytes(4096):
                    dirty.append(f"pair {trial+1} {task} frame {index}")
                sample("GIVE", trial, slot, addr, 1, 1, 0)
    if dirty:
        raise SystemExit("Nonzero at release: " + ", ".join(dirty))
    count = len(CASES) * 14
    print(f"QEMU: {len(CASES) * 2} initial address spaces with both guards OK, "
          f"{count} zeroed releases, {count} rejected double frees")


def check_tables(vm, symbols, read_word, frames, dump, entries):
    # The allocator uses the first free frames in ascending order. Check the
    # retired tables against this independent list, excluding CPU-set A/D bits.
    nx = 1 << 63

    def check(addr, expected):
        entry = read_word(addr)
        if (entry & ~0x60 if expected else entry) != expected:
            raise SystemExit(f"Page entry {addr:#x}={entry:#x}, expected {expected:#x}")

    start = symbols["guard_start"]
    guards = set()
    for slot, name in enumerate(("stack_bottom", "pool", "pool_b", "irq_stacks",
                                 "irq_b", "user_stacks", "user_b", "emergency")):
        bottom = start + slot * 16384 + 4096 + (49152 if slot else 0)
        if symbols[name] != bottom or bottom % 4096:
            raise SystemExit("Invalid protected stack layout")
        guards.update((bottom - 4096, bottom + (8192 if slot else 57344)))
    if not read_word(symbols["__stack_chk_guard"]):
        raise SystemExit("Missing GCC stack guard")
    for i in range(256):
        gate = read_word(symbols["idt"] + 16 * i)
        if (gate >> 16) & 0xffffffff != ((0xee if i == 128 else 0x8e) << 24 |
                                          (int(i == 8) << 16) | 8):
            raise SystemExit(f"Unexpected privilege or IST for gate {i}")
    check(symbols["pml4"], symbols["pdpt"] | 3)
    check(symbols["pdpt"], symbols["pd"] | 3)
    check(symbols["pd"], symbols["kernel_pt"] | 3)
    for i in range(512):
        addr = 4096 * i
        flags = nx | 3
        if symbols["image_start"] <= addr < symbols["ro_start"]:
            flags = 1
        elif symbols["ro_start"] <= addr < symbols["rw_start"]:
            flags = nx | 1
        check(symbols["kernel_pt"] + i * 8, 0 if addr in guards else addr | flags)
        if i:
            for table in ("pml4", "pdpt", "pd"):
                addr = symbols[table] + i*8
                check(addr, entries.get(addr,0))
        check(symbols["scratch_pt"] + i * 8, 0)
    for slot in range(2):
        expected = user_entries(symbols, frames[slot * 7:slot * 7 + 7])
        for i in range(2048):
            check(symbols["space_audit"] + 16384 * slot + i * 8, expected.get(i, 0))
        for i in range(8192 // 8):
            check(symbols["user_stacks"] + 16384 * slot + 8 * i, 0)
    for addr in frames:
        monitor(vm, "pmemsave", val=addr, size=4096, filename=str(dump))
        if dump.read_bytes() != bytes(4096):
            raise SystemExit(f"Reclaimed frame {addr:#x} not cleared")
    print("QEMU: supervisor kernel, RX code, RW/NX data and stacks, 14 free frames wiped")


def check_spaces(calls, events, symbols, frames, live, resumes):
    gates = [(v, e, cpl, cpu) for v, e, cpl, cpu in events if v == 49 or cpl == 3]
    if len(gates) != 8 * len(CASES):
        raise SystemExit("Incomplete privilege trace")

    def restored(index, cpu, user):
        # Software INT pushes the next RIP. Read the five actual hardware
        # words with GDB and the restored GPRs at the same instruction.
        expect = (cpu["RIP"] + 2, 0x23 if user else 8, cpu["RFL"],
                  cpu["RSP"], 0x1b if user else 16)
        if live[index] != expect:
            raise SystemExit(f"Privilege frame mismatch at return {index}: {live[index]} vs {expect}")
        for reg in GPRS:
            if resumes[index][reg] != cpu[reg]:
                raise SystemExit(f"Privilege return {index}: changed {reg}")

    for trial, (message, vector, error, target, site) in enumerate(CASES):
        group = gates[8*trial:8*trial+8]
        expected = [(128, 0), (128, 0), (vector, error), (128, 0)]
        if [(v, err) for v, err, _, _ in group[1::2]] != expected:
            raise SystemExit(f"Unexpected Ring 3 trap sequence in {message}")
        ops = calls["vm_pages"][6*trial:6*trial+6]
        if [(r["RDI"], r["RDX"], r["RCX"]) for r in ops] != [
                (s, op, trial) for s, op in ((0, 2), (0, 0), (1, 2), (1, 0), (0, 1), (1, 1))]:
            raise SystemExit("Missing page dirty, reuse or retirement step")
        for i, (_, _, cpl, cpu) in enumerate(group[1::2]):
            slot = i % 2
            j = len(resumes) - len(gates) + 8*trial + 2*i
            leave = calls["vm_leave"][4*trial+i]
            host = group[2*i]
            top = symbols["user_stacks"] + slot * 16384 + 8192
            if (host[:3] != (49, 0, 0) or host[3]["CR3"] != symbols["pml4"] or cpl != 3 or
                    cpu["CR3"] != frames[7*slot] or not cpu["CR0"] & (1 << 16) or
                    cpu["CR4"] & 0x300000 != 0x300000 or not cpu["EFER"] & (1 << 11) or
                    cpu["RSI"] != (42, 1, 42, 2)[i] or
                    cpu["R13"] != trial or cpu["RFL"] & 0x3000 or
                    leave["RDI"] != slot or leave["RSI"] != cpu["CR3"] or
                    leave["RDX"] != top - 176 or resumes[j]["RSP"] != top - 40):
                raise SystemExit(f"Bad Ring 3 transition {trial}/{i}")
            restored(j+1, host[3], False)
            if i < 2:
                if live[j] != (0x40000000, 0x23, 2, 0x40004000, 0x1b):
                    raise SystemExit("Bad initial privilege frame")
                for reg in GPRS:
                    if resumes[j][reg] != {"RDI": slot, "R13": trial}.get(reg, 0):
                        raise SystemExit("Uninitialized user register " + reg)
            else:
                restored(j, group[2*slot+1][3], True)
        fault = group[5][3]
        addr = symbols[target] if isinstance(target, str) else target
        pc = 0x40000000 + symbols[site] - symbols["user_code"] if site else addr
        if fault["RIP"] != pc or (vector == 14 and fault["CR2"] != addr):
            raise SystemExit(f"Unexpected fault site or address in {message}")
        print(f"QEMU: {message}, CPL3 vector {vector} error {error}, B resumed and exited")
    print("QEMU: 8 private pairs, 15 GPRs and 5 frame words match host and user returns")


def register(regs, name, digits=16):
    values = re.findall(rf"(?<!\S){name}=(\S+)", regs)
    if len(values) != 1 or not re.fullmatch(rf"[0-9a-fA-F]{{{digits}}}", values[0]):
        raise ValueError(f"Missing, duplicate or malformed {name}")
    return int(values[0], 16)


def report_stop(regs, symbols, reason):
    phase = os.environ.get("AVIS_TEST_PHASE", "baseline")
    print(f"{sys.argv[0]} phase={phase}: {reason}\n"
          f"Expected normal return RAX=0x41564953 RSP={symbols['stack_top']:#x} "
          f"RIP={symbols['idle']+1:#x}\nFirst paused info registers (raw): {regs!r}",
          file=sys.stderr, flush=True)


def wait_idle(vm, symbols):
    # HMP formats register groups separately. Never sample a moving vCPU:
    # a single live reply can mix the caller's RSP with the final HLT.
    deadline = time.monotonic() + 6
    while True:
        monitor(vm, "stop")
        state = monitor(vm, "query-status")
        if state["running"] or state["status"] != "paused":
            raise SystemExit(f"CPU did not pause: {state}")
        regs = hmp(vm, "info registers")
        # Ignore firmware and intermediate halts. Keep the first idle halt
        # paused through the memory snapshot, even if a register is wrong.
        if "HLT=1" in regs and "CS64" in regs and f"RIP={symbols['idle'] + 1:016x}" in regs:
            break
        if time.monotonic() >= deadline:
            report_stop(regs, symbols, "idle timeout")
            raise SystemExit("Boot did not finish before the deadline")
        monitor(vm, "cont")
        time.sleep(0.05)

    try:
        rax = register(regs, "RAX")
        register(regs, "RSP")
        if register(regs, "RIP") != symbols["idle"] + 1 or register(regs, "RFL", 8) & 0x600:
            raise ValueError("Invalid idle RIP or interrupt/direction flag")
    except ValueError as error:
        report_stop(regs, symbols, error)
        raise SystemExit(str(error)) from None
    return regs, rax


def check_return(regs, rax, symbols, failure=SystemExit):
    # Some probes deliberately stop on another stack. Only a normal
    # kernel_entry return must restore stack_top.
    rsp = register(regs, "RSP")
    bad_rax = rax != 0x41564953
    bad_rsp = rsp != symbols["stack_top"]
    if bad_rax or bad_rsp:
        report_stop(regs, symbols, f"RAX={rax:#x} bad={bad_rax} RSP={rsp:#x} bad={bad_rsp}")
        if bad_rax:
            raise failure(f"kernel stop {rax:#x}")
        raise failure(f"kernel RSP {rsp:#x}, expected {symbols['stack_top']:#x}")


def run(vm, symbols, log, args, code):
    if "QMP" not in json.loads(vm.stdout.readline()):
        raise SystemExit("No QEMU monitor greeting")
    monitor(vm, "qmp_capabilities")
    output = "" if args.abi else observe_returns(log.parent, symbols, code, args.ram)
    regs, rax = wait_idle(vm, symbols)
    serial = log.read_bytes()
    read_word, data = snapshot(vm, symbols, log.with_name("low.bin"))
    frames = []
    if args.abi:
        if serial != b"AB\0I\n" or rax != 0x414249:
            raise SystemExit(f"ABI test failed: RAX={rax:#x}")
        print("QEMU ABI: COM1 FIFO, stop_boot, RBX/RBP/R12-R15 and RSP OK (boot x5, A x4, B x4)")
    else:
        check_public_log(serial)
        print(serial.decode("ascii", errors="replace"), end="", flush=True)
        print(f"QEMU: CS64 RAX={rax:#x} HLT=1", flush=True)
        if rax == 0xe120:
            # Wait for QEMU to close its CPU log before checking the stop.
            return serial, read_word, None, output
        if args.stalled_irq:
            raise SystemExit("Expected stalled irq_thread to halt with 0xe120")
        count = 0
        if rax == 0x41564953:
            layout = state_image(vm, read_word, symbols, log.with_name("meta.bin"))
            count,frames,entries = check_map(data, symbols, args.ram, args.module, layout)
        check_tasks(read_word, symbols["pool"], serial, count)
        check_return(regs, rax, symbols)
        print("QEMU: boot stack restored")
        dispatch = re.findall(r"^DISPATCH (.*)", output, re.M)
        idle = (data[symbols["irq_pending"]], data[symbols["goose_active"]])
        if dispatch != ["0 0"] or idle != (0, 0):
            raise SystemExit(f"Expected irq_pending=0 and goose_active=0 at INT 48 and idle, "
                             f"got {dispatch} and {idle}")
        check_tables(vm, symbols, read_word, frames, log.with_name("frame.bin"), entries)
        check_page_history(log.parent, output, symbols, frames)
    return serial, read_word, frames, output


def main():
    def expired(*_):
        raise SystemExit("QEMU test timed out")

    signal.signal(signal.SIGALRM, expired)
    signal.alarm(10)
    parser = argparse.ArgumentParser()
    parser.add_argument("qemu")
    parser.add_argument("kernel")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--abi", action="store_true")
    parser.add_argument("--ram", type=int, choices=(128, 512, 1024, 4096, 8192, 16384), default=128)
    parser.add_argument("--module", action="store_true")
    mode.add_argument("--pending-irq", action="store_true", help="require IRQ 7 at task A entry")
    mode.add_argument("--pending-all", action="store_true", help="require IRQ0 before all six slices")
    mode.add_argument("--stalled-irq", action="store_true", help="require stalled A to halt on IRQ 8")
    args = parser.parse_args()
    if args.ram > 512:
        signal.alarm(40)
    names = subprocess.check_output(["nm", args.kernel], text=True)
    symbols = {name: int(addr, 16) for addr, _, name in map(str.split, names.splitlines())}
    functions = ["kernel_entry", "serial_init", "serial_write", "serial_write_str",
                 "context_init", "context_switch", "avis_step"]
    functions += ["stop_boot"] if args.abi else ["avis_boot", "avis_finish", "irq_probe", "avis_irq"]
    if not args.abi:
        functions.extend(["preempt_probe", "avis_busy", "hold_ticks", "avis_masked", "irq_resume",
                          "timer_gate", "record_frame", "seed_irq",
                          "avis_pages", "idt_init", "vm_init", "vm_pages", "avis_prepare_users",
                          "user_dispatch", "avis_reap", "vm_enter", "vm_leave"])
    entries = {symbols[name]: name for name in functions}
    # Observe the instruction after each call before the compiler can reuse
    # any register. Resolve addresses from this exact image, including C code.
    code = subprocess.check_output(["objdump", "-d", "--no-show-raw-insn", args.kernel], text=True)
    return_pcs = {int(pc, 16) for pc in
                  re.findall(r"\bcallq?\s+[\da-f]+ <context_switch>\s+([\da-f]+):", code)}
    with TemporaryDirectory(dir="/tmp") as work:
        log = Path(work) / "com1.log"
        trace = Path(work) / "cpu.log"
        # Drive PIT time by guest instructions, including under GDB and host contention.
        cmd = [args.qemu, "-machine", "pc-i440fx-11.1,accel=tcg", "-cpu", CPU, "-smp", "1",
               "-icount", "shift=5",
               "-m", f"{args.ram}M", "-nodefaults",
               "-display", "none", "-no-reboot", "-kernel", args.kernel,
               "-d", "cpu,nochain,int", "-D", str(trace),
               "-dfilter", ",".join(f"{pc:#x}+1" for pc in sorted(entries.keys() | return_pcs)),
               "-serial", f"file:{log}", "-qmp", "stdio"]
        if not args.abi:
            cmd.extend(["-S", "-chardev", f"socket,id=dbg,path={work}/debug.sock,server=on,wait=off",
                        "-gdb", "chardev:dbg"])
        if args.module:
            module = Path(work) / "module.bin"
            module.write_bytes(b"\x5a" * 0x200000)
            cmd.extend(["-initrd", str(module)])
        try:
            with subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as vm:
                try:
                    serial, read_word, frames, output = run(vm, symbols, log, args, code)
                    monitor(vm, "quit")
                    vm.wait(timeout=3)
                finally:
                    if vm.poll() is None:
                        vm.kill()
        except (BrokenPipeError, SystemExit) as error:
            # A bad register can stop the CPU before idle. Prefer the first
            # observed ABI violation to a secondary serial or monitor error.
            if trace.exists():
                partial, returned = read_trace(trace, entries, return_pcs)
                if not args.abi and len(returned) == 9 and len(partial["context_switch"]) == 11:
                    check_restores(partial["context_switch"], returned)
            if isinstance(error, BrokenPipeError):
                raise SystemExit("QEMU stopped before the kernel reached idle") from None
            raise
        calls, returns = read_trace(trace, entries, return_pcs)
        if frames is None:
            return check_irq_stop(args, symbols, read_word, list(interrupt_log(trace)), calls, output, serial)
        last_tick = 12 + (6 if args.pending_all else int(args.pending_irq))
        resumes = check_entries(calls, returns, args.abi, len(serial), read_word, last_tick)
        if not args.abi:
            events = list(interrupt_log(trace))
            live = check_preemption(calls, resumes, symbols, read_word, events, output, last_tick)
            check_spaces(calls, events, symbols, frames, live, resumes)


if __name__ == "__main__":
    main()
