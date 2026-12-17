"""Make isolated faulty builds and require the normal QEMU checker to reject each."""
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory


def copy_sources(work):
    for path in ("Makefile", "kernel.goose"):
        shutil.copy(path, work)
    for path in ("arch", "src"):
        shutil.copytree(path, work / path)


def reject(goose, qemu, name, file, old, new, reason, abi=False):
    with TemporaryDirectory() as directory:
        work = Path(directory)
        copy_sources(work)
        source = work / file
        text = source.read_text()
        if text.count(old) != 1:
            raise SystemExit(f"{name}: update the fault injection point in {file}")
        source.write_text(text.replace(old, new))

        image = "build/abi-test" if abi else "avis-kernel"
        subprocess.run(["make", "-s", f"GOOSE={goose}", image], cwd=work, check=True, timeout=30)
        command = [sys.executable, "tests/boot.py", qemu, str(work / image)]
        if abi:
            command.append("--abi")
        result = subprocess.run(command, capture_output=True, text=True, timeout=12)
        output = result.stdout + result.stderr
        if result.returncode != 1 or any(message not in output for message in reason):
            raise SystemExit(f"{name}: unexpected exit {result.returncode}\n{output}")
        # Verify the detailed host diagnostics above, but keep guest memory
        # addresses and stack contents out of routine successful test output.
        codes = [message for message in reason if message.startswith("RAX=")]
        suffix = " " + codes[0] if codes else ""
        print(f"Rejected {name} (exit {result.returncode}){suffix}", flush=True)


STALL = ("    inc %r12\n    inc %r13", "    nop\n    nop")
STALL_TRACE = "Stalled A: IRQ 7 retried, IRQ 8 halted, irq_ticks=8 hardware=8, 0 slices"


def retry_fixture(source, mode):
    # Poll the master PIC request register with IF clear. No software IRQs
    # or delays measured on the host. AL is scratch at both injection sites.
    latch = """    mov $0x0a, %al
    out %al, $0x20
8:  in $0x20, %al
    test $1, %al
    jz 8b
"""

    def insert(text, anchor, code):
        if text.count(anchor) != 1:
            raise SystemExit(f"{mode}: missing unique fixture site {anchor}")
        return text.replace(anchor, code)

    text = source.read_text()
    if mode == "--stalled-irq":
        text = insert(text, *STALL)
    else:
        text = insert(text, "    int $48", latch + "    int $48")
        if mode == "--pending-all":
            # record_frame runs once per productive slice. The last one
            # returns to the boot stack, so only the first five arm a peer.
            anchor = "    imul $176, %rdi, %rdi"
            text = insert(text, anchor, "    cmp $5, %edi\n    je 9f\n" + latch + "9:\n" + anchor)
    source.write_text(text)


def reject_retry(goose, qemu, name, mode, old, new, failure, success):
    with TemporaryDirectory() as directory:
        work = Path(directory)
        copy_sources(work)
        retry_fixture(work / "arch/x86_64/preempt.S", mode)
        source = work / "src/preempt.goose"
        original = source.read_text()
        command = [sys.executable, "tests/boot.py", qemu, str(work / "avis-kernel"), mode]

        def check(broken):
            subprocess.run(["make", "-s", f"GOOSE={goose}", "avis-kernel"], cwd=work, check=True, timeout=30)
            result = subprocess.run(command, capture_output=True, text=True, timeout=12)
            output = result.stdout + result.stderr
            signature = "0xe120" if broken or mode == "--stalled-irq" else "0x41564953"
            reason = failure if broken else success
            if (result.returncode != int(broken) or reason not in output.splitlines() or
                    f"QEMU: CS64 RAX={signature} HLT=1" not in output.splitlines()):
                raise SystemExit(f"{name}: expected {reason}, exit {result.returncode}\n{output}")

        if original.count(old) != 1:
            # Diagnose an already broken input with the same live fixture.
            check(False)
            raise SystemExit(f"{name}: update the injection point in src/preempt.goose")
        source.write_text(original.replace(old, new))
        check(True)
        source.write_text(original)
        check(False)
        print(f"Rejected {name} (exit 1) | 1 -> 0 | {failure} -> {success}", flush=True)


def retry_tests(goose, qemu):
    reject(goose, qemu, "stalled irq_thread", "arch/x86_64/preempt.S",
           *STALL, ["DEFER 2 -> A", "RAX=0xe120 HLT=1", STALL_TRACE])
    reject_retry(goose, qemu, "dropped iretq retry", "--pending-irq",
                 "if retrying { return 0; }", "return 0;", "IRQ 7 stopped at A entry",
                 "IRQ 7 at A entry, R12=R13=0, same frame restored, 13 ticks")
    reject_retry(goose, qemu, "late stall", "--stalled-irq",
                 "retrying = true;", "retrying = early_ticks > 0;",
                 "IRQ stop expected 8 ticks, got irq_ticks=9 hardware=9", STALL_TRACE)
    reject_retry(goose, qemu, "missing retry reset", "--pending-all",
                 "retrying = false;", "", "IRQ 9 stopped at B entry after A1",
                 "IRQ retries 7,9,11,13,15,17 | A1 B1 A2 B2 A3 B3 | 18 ticks")


def corrupt_once(number, instruction, site="pop %rbx"):
    # Count transfers in this copy only, independently of the register tags.
    return f"""{site}
    .pushsection .bss
.Ltransfer: .quad 0
    .popsection
    incq .Ltransfer(%rip)
    cmpq ${number}, .Ltransfer(%rip)
    jne 9f
    {instruction}
9:"""


def main(goose, qemu):
    # Flip a byte after the guards have been initialized, before the first switch.
    for task, offset in (("A", "0"), ("B", "STACK_STRIDE + 7")):
        site = "first_sp = saved_sp[queue.current];"
        reject(goose, qemu, f"canary {task}", "kernel.goose", site,
               f"pool[{offset}] = 0;\n    {site}",
               [f"CANARY FAIL {task}", f"Canary {task} at", "RAX=0x6 HLT=1"])
    # Keep the counters and final register signature valid, spoil only the stream.
    reject(goose, qemu, "repeated counter", "kernel.goose", "write_count(slot, counter);",
           "write_count(slot, 1);",
           ["Unexpected COM1 sequence", "FINAL A=5 B=5 CANARY OK", "RAX=0x41564953 HLT=1"])
    # The first resume starts the body. Only a real return from yield consumes
    # this value. Both tasks must have printed once before the failure.
    reject(goose, qemu, "wrong yield reply", "kernel.goose",
           "resume(tasks[slot], counter)", "resume(tasks[slot], counter + 1)",
           ["Unexpected COM1 sequence: b'AVIS\\nA=1\\nB=1\\n'", "RAX=0x7 HLT=1"])
    reject(goose, qemu, "premature coroutine result", "kernel.goose",
           "if suspended { value }", "if suspended { result(tasks[slot]) + value }",
           ["Unexpected COM1 sequence: b'AVIS\\nA=1\\n'", "RAX=0xbad7 HLT=1"])
    # Discard the saved high half of RBP. A zero frame pointer would mask this.
    reject(goose, qemu, "truncated RBP", "arch/x86_64/context.S", "pop %rbp",
           "pop %rbp\n    mov %ebp, %ebp", ["ABI test failed", "RAX=0xbad5"], abi=True)
    # Damage only a task's restored frame, leaving the boot registers intact.
    for slot, task in enumerate("AB"):
        reject(goose, qemu, f"{task}-only RBP", "arch/x86_64/context.S", "pop %rbx",
               f"pop %rbx\n    cmp ${slot}, %r12\n    jne 9f\n    mov $42, %ebp\n9:",
               [f"task {task}", "RBP", "0x2a", "RAX=0x41564953 HLT=1"])
    reject(goose, qemu, "boot return", "arch/x86_64/context.S", "pop %rbx",
           corrupt_once(11, "xor $1, %rbp"), ["Switch 11: RBP=", "RAX=0x41564953 HLT=1"])
    for number, task in enumerate(("A", "B", "boot"), 13):
        reject(goose, qemu, f"last {task} restore", "arch/x86_64/context.S", "pop %rbx",
               corrupt_once(number, "mov %r15d, %r15d"), ["ABI test failed", "RAX=0xbad5"], abi=True)
    # The caller repairs RSP before it returns. Only a callee-entry check sees it.
    reject(goose, qemu, "misaligned serial_write", "arch/x86_64/serial.S",
           "    call serial_write\n", "    sub $8, %rsp\n    call serial_write\n    add $8, %rsp\n",
           ["serial_write entry", "RSP%16=0", "RAX=0x41564953 HLT=1"])
    reject(goose, qemu, "disabled COM1 FIFO", "arch/x86_64/serial.S",
           "mov $7, %al", "mov $0, %al", ["ABI test failed", "RAX=0xbad8"], abi=True)
    reject(goose, qemu, "damaged iretq flags", "arch/x86_64/interrupts.S",
           "    iretq\n", "    andq $-2, 16(%rsp)\n    iretq\n", ["RAX=0xe102 HLT=1"])
    reject(goose, qemu, "masked with IF clear", "arch/x86_64/interrupts.S",
           "    sti\n2:  xor", "    cli\n2:  xor", ["PIC mask: expected IF=1", "MASKED 0"])
    # Alter the live stack after record_frame copied it. The alternate
    # continuation keeps both counters in step, so the serial log still passes.
    site = "    rep movsq\n    ret"
    redirect = """    rep movsq
    movq $8f, -40(%rsi)
    ret
8:  cmp %r12, %r13
    je irq_thread
    jmp irq_thread+3"""
    reject(goose, qemu, "changed iretq RIP", "arch/x86_64/preempt.S", site,
           redirect, ["iretq RIP=", "RAX=0x41564953"])
    reject(goose, qemu, "changed iretq RFLAGS", "arch/x86_64/preempt.S", site,
           "    rep movsq\n    xorq $0x400, -24(%rsi)\n    ret", ["iretq RFLAGS=", "RAX=0x41564953"])
    reject(goose, qemu, "uncleared pending switch", "arch/x86_64/preempt.S",
           "movb $0, irq_pending(%rip)", "nop", ["irq_pending=0", "['1 0'] and (1, 0)"])
    reject(goose, qemu, "late pending clear", "arch/x86_64/preempt.S",
           "    movb $0, irq_pending(%rip)\n    int $48",
           "    int $48\n    movb $0, irq_pending(%rip)", ["irq_pending=0", "['1 0'] and (0, 0)"])
    reject(goose, qemu, "stale request at idle", "arch/x86_64/preempt.S",
           "    int $48", "    int $48\n    movb $1, irq_pending(%rip)",
           ["irq_pending=0", "['0 0'] and (1, 0)"])
    reject(goose, qemu, "lost R12", "arch/x86_64/context.S", "pop %r12",
           "pop %r12\n    mov $42, %r12", ["task A dispatch 1: R12=0x2a"])
    reject(goose, qemu, "lost pending switch", "arch/x86_64/interrupts.S",
           "movb $1, irq_pending", "movb $0, irq_pending", ["BUSY EXIT", "RAX=0xe203"])
    reject(goose, qemu, "synchronous trap inside Goose", "arch/x86_64/preempt.S",
           "hold_ticks:\n", "hold_ticks:\n    int3\n", ["RAX=0xe103"])
    retry_tests(goose, qemu)
    site = "mov %rsi, boot_info(%rip)"
    for name, change in (("absent map", "andl $-65, (%rsi)"),
                         ("unmapped table", "movl $0x1ffff8, 48(%rsi)"),
                         ("short record", "movl 48(%rsi), %eax\n    movl $19, (%rax)")):
        reject(goose, qemu, name, "arch/x86_64/boot.S", site, site + "\n    " + change,
               ["INVALID MAP", "RAX=0xe301"])
    site = "for p in FIRST_PAGE { states[p] = 0; }"
    reject(goose, qemu, "reserved page", "src/pages.goose", site,
           site + "\n    states[256] = FREE_PAGE;", ["INVALID PAGE", "RAX=0xe302"])
    reject(goose, qemu, "RWX user code", "arch/x86_64/spaces.S", "or $5, %rax",
           "or $7, %rax", ["USER STATE FAIL", "RAX=0xe407"])
    reject(goose, qemu, "user bit on kernel branch", "arch/x86_64/spaces.S",
           "$pd+3, WINDOW", "$pd+7, WINDOW", ["Page entry", "RAX=0x41564953"])
    reject(goose, qemu, "uncleared user data", "arch/x86_64/spaces.S",
           "    rep movsb", "    rep movsb\n    movq $42, WINDOW+20480", ["USER STATE FAIL", "RAX=0xe407"])
    for offset in (8, 24):
        store = f"mov %rax, WINDOW+12288+{offset}"
        reject(goose, qemu, f"executable user page +{offset}", "arch/x86_64/spaces.S",
               "bts $63, %rax\n    " + store, store, ["USER STATE FAIL", "RAX=0xe407"])
    # Switches 10 and 11 save A and B for the last time. Neither resumes.
    save = "mov %rsp, (%rdi)"
    for number, task in enumerate("AB", 10):
        reject(goose, qemu, f"last {task} save", "arch/x86_64/context.S", save,
               corrupt_once(number, "movq $42, 32(%rsp)", save),
               [f"task {task} final frame: RBP=0x2a", "RAX=0x41564953 HLT=1"])


if __name__ == "__main__":
    main(*sys.argv[1:])
