"""Boot the unchanged kernel. Read the CPU state through QEMU's monitor."""
import json
import subprocess
import sys
import time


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


qemu, kernel = sys.argv[1:]
cmd = [qemu, "-machine", "pc,accel=tcg", "-m", "32M", "-nodefaults",
       "-display", "none", "-no-reboot", "-kernel", kernel, "-qmp", "stdio"]
with subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as vm:
    try:
        if "QMP" not in json.loads(vm.stdout.readline()):
            raise SystemExit("No QEMU monitor greeting")
        monitor(vm, "qmp_capabilities")
        deadline = time.monotonic() + 6
        while True:
            regs = monitor(vm, "human-monitor-command", **{"command-line": "info registers"})
            if "HLT=1" in regs and "CS64" in regs and "RAX=0000000041564953" in regs:
                print("QEMU: avis_boot returned AVIS in 64-bit mode, CPU halted")
                break
            if time.monotonic() >= deadline:
                raise SystemExit("Boot did not finish\n" + regs[:600])
            time.sleep(0.05)
    finally:
        vm.kill()
