"""Check COM1, QMP memory and the CPU at actual call boundaries in QEMU."""
import argparse
import json
import os
from pathlib import Path
import re
import signal
import struct
import subprocess
from tempfile import TemporaryDirectory
import time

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


def check_map(data, symbols, ram, module):
    """Independently rebuild the expected free set from the loader's records."""
    info, = struct.unpack_from("<Q", data, symbols["boot_info"])
    length, pos = struct.unpack_from("<II", data, info + 44)
    end = pos + length
    available, reserved = set(), set(range(512))
    while pos < end:
        size, start, count, kind = struct.unpack_from("<IQQI", data, pos)
        if size < 20 or pos + size + 4 > end:
            raise SystemExit("Broken Multiboot memory record")
        stop = min(start + count, ram << 20)
        if kind == 1:
            available.update(range((start + 4095) // 4096, stop // 4096))
        else:
            reserved.update(range(start // 4096, (stop + 4095) // 4096))
        pos += size + 4
    nmods, mods = struct.unpack_from("<II", data, info + 20)
    if nmods != int(module) or not available or max(available) < (ram - 1) * 256:
        raise SystemExit("Unexpected Multiboot module or RAM size")
    for i in range(nmods):
        lo, hi = struct.unpack_from("<II", data, mods + i * 16)
        if hi - lo != 0x200000 or hi <= 0x200000:
            raise SystemExit("Test module does not cross the reservation boundary")
        reserved.update(range(lo // 4096, (hi + 4095) // 4096))
    free = available - reserved
    table = symbols["page_state"]
    for p, state in enumerate(data[table:table + 131072]):
        if state != int(p in free):
            raise SystemExit(f"PFN {p:#x}: unexpected state {state}")
    print(f"QEMU: {ram} MiB, {nmods} modules, {len(free)} free frames match Multiboot")
    return free


def check_tasks(read_word, pool, serial, pages):
    # An exact sequence also rejects skips, duplicate lines and extra output.
    expected = ["AVIS"]
    for n in range(1, 6):
        expected.extend([f"A={n}", f"B={n}"])
    expected.append("FINAL A=5 B=5 CANARY OK")
    expected.extend(["IRQ 1", "IRQ 2", "IRQ 3", "IRQ 4", "IRET OK MASKED 0"])
    expected.extend(["BUSY EXIT", "DEFER 2 -> A", "PREEMPT A1", "PREEMPT B1",
                     "PREEMPT A2", "PREEMPT B2", "PREEMPT A3", "PREEMPT B3"])
    expected.append(f"PAGES {pages} EXHAUST REUSE OK")
    expected.extend(["USER A 42", "USER B 1", "PF A WRITE RX STOP",
                     "USER B 2 EXIT", "RECLAIM 14 ISOLATION OK"])
    for slot, task in enumerate("AB"):
        base = pool + slot * 8192
        guard = read_word(base)
        target = (0xA5 + slot) * 0x0101010101010101
        if guard != target:
            raise SystemExit(f"Canary {task} at {base:#x}: {guard:#018x}, expected {target:#018x}")
    if serial != ("\n".join(expected) + "\n").encode():
        raise SystemExit(f"Unexpected COM1 sequence: {serial!r}")
    for slot, task in enumerate("AB"):
        top = pool + (slot + 1) * 8192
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


def check_entries(calls, returns, abi, byte_count, read_word):
    resumes = calls.pop("irq_resume", [])
    # Missing or partial traces must not turn an alignment check into a no-op.
    expected = {"context_init": 2, "context_switch": 15 if abi else 11,
                "avis_step": 2 if abi else 10, "serial_write": byte_count,
                "serial_write_str": 2 if abi else 3, "avis_irq": 20,
                "timer_gate": 4, "record_frame": 6, "seed_irq": 2,
                "vm_pages": 4, "vm_enter": 4, "vm_leave": 4,
                "user_dispatch": 4, "avis_reap": 4}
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


def observe_returns(work, symbols, code):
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
printf "IRET %lx %lx %lx %lx %lx %lx %lx %d %d\\n", $rsp, $p[0], $p[1], $p[2], $p[3], $p[4], *$ticks, *$pending, *$active
continue
end
hbreak *{symbols['idle']}
continue
detach
""")
    try:
        proc = subprocess.run(["gdb", "-nx", "-q", "-batch", "-x", str(script)],
                              env=dict(os.environ, DEBUGINFOD_URLS="", LC_ALL="C"),
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=6)
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise SystemExit(f"Cannot inspect interrupt returns with GDB: {exc}") from None
    if proc.returncode:
        raise SystemExit(f"GDB interrupt trace failed:\n{proc.stdout[-800:]}")
    return proc.stdout


def check_observations(output, resumes):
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
    if len(records) != len(resumes):
        raise SystemExit(f"Unexpected iretq count: {len(records)} vs {len(resumes)}")
    ticks = [0, 1, 2, 3, 4, 5, 6, 6, 7, 8, 9, 10, 11] + [12] * 9
    for i, (record, ret) in enumerate(zip(records, resumes)):
        if len(record) != 9 or record[0] != ret["RSP"] or record[6] != ticks[i]:
            raise SystemExit(f"iretq {i}: wrong frame address or tick")
        # Only the two interrupts during avis_busy may return with a pending request.
        expected = int(i in (5, 6))
        if record[-2:] != (expected, expected):
            raise SystemExit(f"iretq {i}: bad irq_pending/goose_active {record[-2:]}")
    print("QEMU: IRQ0 masked, IF=1 at both reloads, pending=1 twice then 0 at INT 48 and idle")
    return [record[1:6] for record in records]


def check_preemption(calls, resumes, symbols, read_word, events, output):
    # One breakpoint, four probe IRQs, two deferred IRQs, one software
    # dispatch, six preemptions. Deferred IRQs never enter Goose.
    ticks = [r["RCX"] for r in calls["avis_irq"]]
    irqs = [r for vector, err, cpl, r in events if (vector, err, cpl) == (32, 0, 0)]
    if (ticks != [0, 1, 2, 3, 4, 6, 7, 8, 9, 10, 11, 12] + [12] * 8 or
            len(resumes) != 22 or len(irqs) != 12):
        raise SystemExit(f"Unexpected IRQ sequence: {ticks}, {len(resumes)} returns")
    live = check_observations(output, resumes)
    regs = "R15 R14 R13 R12 R11 R10 R9 R8 RBP RDI RSI RDX RCX RBX RAX".split()
    fields = ("RIP", "CS", "RFLAGS", "RSP", "SS")
    for i, cpu in enumerate(irqs[:6]):
        expected = (cpu["RIP"], 8, cpu["RFL"] | (1 << 16), cpu["RSP"], 16)
        if live[i + 1] != expected:
            raise SystemExit(f"IRQ {i+1}: iretq frame differs from interrupted CPU")
    counts = [0, 0]
    for i in range(6):
        slot = i % 2
        base = symbols["irq_stacks"] + 8192 * slot
        hist = symbols["irq_history"] + 176 * i
        frame = [read_word(hist + k * 8) for k in range(22)]
        cpu = irqs[6 + i]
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
            ret = resumes[9 + i]
            if ret["RSP"] != base + 8192 - 40 or [ret[r] for r in regs] != frame[:15]:
                raise SystemExit(f"Damaged IRQ restore {i}")
            for name, actual, saved in zip(fields, live[9 + i], frame[17:]):
                if actual != saved:
                    raise SystemExit(f"IRQ {'AB'[slot]} iretq {name}={actual:#x}, saved {saved:#x}")
        else:
            # The last two suspended stacks will never execute another iretq.
            addr = base + 8192 - 176
            for j, saved in enumerate(frame):
                if read_word(addr + 8 * j) != saved:
                    raise SystemExit(f"IRQ {'AB'[slot]} final frame mismatch at +{8*j}")
        print(f"IRQ {'AB'[slot]} RIP={frame[17]:#x} R12={frame[3]} "
              + ("15 GPRs + RIP/CS/RFLAGS/RSP/SS restored after peer" if i < 4 else "final slice"))


def check_tables(vm, symbols, read_word, frames, dump):
    # The allocator uses the first free frames in ascending order. Check the
    # retired tables against this independent list, excluding CPU-set A/D bits.
    nx = 1 << 63

    def check(addr, expected):
        entry = read_word(addr)
        if (entry & ~0x60 if expected else entry) != expected:
            raise SystemExit(f"Page entry {addr:#x}={entry:#x}, expected {expected:#x}")

    check(symbols["pd"], symbols["kernel_pt"] | 3)
    for i in range(512):
        addr = 4096 * i
        flags = nx | 3
        if symbols["image_start"] <= addr < symbols["ro_start"]:
            flags = 1
        elif symbols["ro_start"] <= addr < symbols["rw_start"]:
            flags = nx | 1
        check(symbols["kernel_pt"] + i * 8, addr | flags)
        if i:
            check(symbols["pd"] + i * 8, 0)
        check(symbols["scratch_pt"] + i * 8, 0)
    for slot in range(2):
        _, pdpt, pd, pt, code, data, stack = frames[slot * 7:slot * 7 + 7]
        expected = {0: pdpt | 7, 512: symbols["pd"] | 3, 513: pd | 7, 1024: pt | 7,
                    1536: code | 5, 1537: data | nx | 7, 1539: stack | nx | 7}
        for i in range(2048):
            check(symbols["space_audit"] + 16384 * slot + i * 8, expected.get(i, 0))
    for i in range(2 * 8192 // 8):
        check(symbols["user_stacks"] + 8 * i, 0)
    for addr in frames:
        monitor(vm, "pmemsave", val=addr, size=4096, filename=str(dump))
        if dump.read_bytes() != bytes(4096):
            raise SystemExit(f"Reclaimed frame {addr:#x} not cleared")
    print("QEMU: supervisor kernel, RX code, RW/NX data and stacks, 14 free frames wiped")


def check_spaces(calls, events, symbols, frames):
    users = [event for event in events if event[2] == 3]
    if [(v, err) for v, err, _, _ in users] != [(128, 0), (128, 0), (14, 7), (128, 0)]:
        raise SystemExit("Unexpected Ring 3 trap sequence")
    for i, (_, _, _, cpu) in enumerate(users):
        slot = i % 2
        leave = calls["vm_leave"][i]
        if (cpu["CR3"] != frames[7 * slot] or not cpu["CR0"] & (1 << 16) or
                not cpu["EFER"] & (1 << 11) or cpu["RSI"] != (42, 1, 42, 2)[i] or
                leave["RDI"] != slot or leave["RSI"] != cpu["CR3"] or
                leave["RDX"] != symbols["user_stacks"] + (slot + 1) * 8192 - 176):
            raise SystemExit(f"Bad Ring 3 transition {i}")
    fault = users[2][3]
    pc = 0x40000000 + symbols["user_fault"] - symbols["user_code"]
    if fault["RIP"] != pc or fault["CR2"] != 0x40000000:
        raise SystemExit("Unexpected user fault address")
    print(f"QEMU: CPL3 CR3 A={frames[0]:#x} B={frames[7]:#x}, "
          f"#PF(7) at RIP={pc:#x} CR2=0x40000000, B resumed and exited")


def run(vm, symbols, log, args, code):
    if "QMP" not in json.loads(vm.stdout.readline()):
        raise SystemExit("No QEMU monitor greeting")
    monitor(vm, "qmp_capabilities")
    deadline = time.monotonic() + 6
    output = "" if args.abi else observe_returns(log.parent, symbols, code)
    while True:
        regs = hmp(vm, "info registers")
        # HLT advances RIP by one. Ignore firmware halts before our idle loop.
        if "HLT=1" in regs and "CS64" in regs and f"RIP={symbols['idle'] + 1:016x}" in regs:
            break
        if time.monotonic() >= deadline:
            raise SystemExit(f"Boot did not finish: {log.read_bytes()!r}\n{regs[:600]}")
        time.sleep(0.05)

    rax = int(regs.split("RAX=")[1].split()[0], 16)
    flags = int(regs.split("RFL=")[1].split()[0], 16)
    if flags & 0x600:
        raise SystemExit("Interrupt or direction flag set at idle")
    serial = log.read_bytes()
    read_word, data = snapshot(vm, symbols, log.with_name("low.bin"))
    frames = []
    if args.abi:
        if serial != b"AB\0I\n" or rax != 0x414249:
            raise SystemExit(f"ABI test failed: RAX={rax:#x}, serial={serial!r}\n{regs[:600]}")
        print("QEMU ABI: COM1 FIFO, stop_boot, RBX/RBP/R12-R15 and RSP OK (boot x5, A x4, B x4)")
    else:
        print(serial.decode("ascii", errors="replace"), end="", flush=True)
        print(f"QEMU: CS64 RAX={rax:#x} HLT=1", flush=True)
        free = check_map(data, symbols, args.ram, args.module) if rax == 0x41564953 else set()
        check_tasks(read_word, symbols["pool"], serial, len(free))
        if rax != 0x41564953 or f"RSP={symbols['stack_top']:016x}" not in regs:
            raise SystemExit("Bad boot result or stack\n" + regs[:600])
        print("QEMU: boot stack restored")
        dispatch = re.findall(r"^DISPATCH (.*)", output, re.M)
        idle = (data[symbols["irq_pending"]], data[symbols["goose_active"]])
        if dispatch != ["0 0"] or idle != (0, 0):
            raise SystemExit(f"Expected irq_pending=0 and goose_active=0 at INT 48 and idle, "
                             f"got {dispatch} and {idle}")
        frames = [p * 4096 for p in sorted(free)[:14]]
        check_tables(vm, symbols, read_word, frames, log.with_name("frame.bin"))
    return len(serial), read_word, frames, output


def main():
    def expired(*_):
        raise SystemExit("QEMU test timed out")

    signal.signal(signal.SIGALRM, expired)
    signal.alarm(10)
    parser = argparse.ArgumentParser()
    parser.add_argument("qemu")
    parser.add_argument("kernel")
    parser.add_argument("--abi", action="store_true")
    parser.add_argument("--ram", type=int, choices=(128, 512), default=128)
    parser.add_argument("--module", action="store_true")
    args = parser.parse_args()
    names = subprocess.check_output(["nm", args.kernel], text=True)
    symbols = {name: int(addr, 16) for addr, _, name in map(str.split, names.splitlines())}
    functions = ["kernel_entry", "serial_init", "serial_write", "serial_write_str",
                 "context_init", "context_switch", "avis_step"]
    functions += ["stop_boot"] if args.abi else ["avis_boot", "avis_finish", "irq_probe", "avis_irq"]
    if not args.abi:
        functions.extend(["preempt_probe", "avis_busy", "hold_ticks", "avis_masked", "irq_resume",
                          "timer_gate", "record_frame", "seed_irq",
                          "avis_pages", "vm_init", "vm_pages", "avis_prepare_users",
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
        cmd = [args.qemu, "-machine", "pc-i440fx-11.1,accel=tcg", "-cpu", "qemu64", "-smp", "1",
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
                    byte_count, read_word, frames, output = run(vm, symbols, log, args, code)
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
        resumes = check_entries(calls, returns, args.abi, byte_count, read_word)
        if not args.abi:
            events = list(interrupt_log(trace))
            check_preemption(calls, resumes, symbols, read_word, events, output)
            check_spaces(calls, events, symbols, frames)


if __name__ == "__main__":
    main()
