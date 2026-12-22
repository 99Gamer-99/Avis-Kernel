"""Exercise the serial reader at every possible boundary, without a VM."""
from types import SimpleNamespace
from unittest.mock import patch
import login as t


def reader(chunks, terms):
    vm = t.Guest.__new__(t.Guest)
    vm.p = SimpleNamespace(stdout=SimpleNamespace(fileno=lambda: 42))
    vm.read, vm.serial = bytearray(), bytearray()
    with patch.object(t.select, "select", return_value=([42], [], [])), \
            patch.object(t.os, "read", side_effect=[*chunks, b""]):
        return [vm.wait(term) for term in terms]


def stopped(parts, terms=(t.PROMPT,), reason="guest stopped (APP FAULT 32)"):
    try:
        reader(parts, terms)
    except RuntimeError as exc:
        t.require(str(exc) == reason, "unexpected failure mode")
        return
    raise AssertionError("serial fault accepted as success")


if __name__ == "__main__":
    fault = b"APP FAULT"
    suffix = b" 32 0 REAP 124 OK\n" + t.PROMPT
    for i in range(1, len(fault)):
        stopped([b"\n"+fault[:i], fault[i:]+suffix])
    stopped([bytes([byte]) for byte in fault+suffix])
    stopped([fault], reason="guest stopped")
    stopped([fault+suffix])
    stopped([b"APP ", b"FAULT"+suffix], (b"APP ", t.PROMPT))
    stopped([b""], reason="guest stopped")
    t.require(reader([b"APP FAU", b"X\nLog", b"in: Pass", b"word: "], [t.LOGIN, t.PASS]) ==
              [b"APP FAUX\nLogin: ", t.PASS], "split prompt or near match")
    print("Serial: all 8 fault splits, bytewise, complete, EOF and split prompts OK")
