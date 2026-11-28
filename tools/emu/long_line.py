"""Replace one dialogue string with an N-line test string, to see how the
text box copes with more lines than the original (isolated emulator only).

Usage:  python tools/emu/long_line.py LINES [--skip K] [--range LO HI] [--at ADDR]
            [--hook 0x8007EF48|0x80081190|0x80050E8C] [--timeout S]

Breaks where a script string is handed over: by default the speak function
0x8007EF48 (string in a0; it copies the string to the stack before calling
the renderer 0x80081190, so the renderer only ever sees the copy). The
renderer itself (0x80081190, a3) and the ETC/TEL renderer (0x80050E8C, a0)
can be hooked instead for strings drawn without speak. After K
calls (default 0) whose string lies in [LO, HI) (default 0x80197000-
0x801B0000, the SERIFU/DATE/EVENT load area), it writes a test string of
LINES Japanese lines ("テスト　１行目です。" ...) at ADDR (default 0x800F8000,
the top of primitive pool A's second buffer, unused in the RAM census,
game-internals "RAM map") and points the argument at it, then detaches.
The game draws it in place of the original line: watch whether it scrolls,
whether the scene goes on, and whether anything breaks.
"""

from __future__ import annotations

import socket
import struct
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from gdbstub import REG_NAMES, Gdb  # noqa: E402

DIGITS = "０１２３４５６７８９"


def test_string(lines: int) -> bytes:
    parts = []
    for k in range(1, lines + 1):
        num = "".join(DIGITS[int(c)] for c in str(k))
        parts.append(f"テスト　{num}行目です。".encode("shift_jis"))
    return b" ".join(parts) + b"\0"


def main() -> None:
    args = sys.argv[1:]
    if not args:
        sys.exit(__doc__)
    lines = int(args[0])
    opt = {"--skip": "0", "--at": "0x800F8000", "--hook": "0x8007EF48", "--timeout": "300"}
    lo, hi = 0x80197000, 0x801B0000
    i = 1
    while i < len(args):
        if args[i] == "--range":
            lo, hi = int(args[i + 1], 0), int(args[i + 2], 0)
            i += 3
        else:
            opt[args[i]] = args[i + 1]
            i += 2
    skip, at, renderer = int(opt["--skip"]), int(opt["--at"], 0), int(opt["--hook"], 0)
    reg = "a3" if renderer == 0x80081190 else "a0"
    data = test_string(lines)
    deadline = time.time() + float(opt["--timeout"])
    g = Gdb()
    g.break_at(renderer)
    # The hooked function is called every frame with the same string while
    # it shows, so count distinct strings and swap every call of the target
    # one, until the scene moves on to another string.
    last, target, swaps = None, None, 0
    try:
        while time.time() < deadline:
            try:
                g.cont(timeout=max(1.0, deadline - time.time()))
            except socket.timeout:
                g.interrupt()
                break
            s = g.regs()[reg]
            if not lo <= s < hi:
                continue
            if target is not None:
                if s != target:
                    print(f"next string at {s:#x} after {swaps} swapped call(s)", flush=True)
                    break
            elif s != last:
                last = s
                if skip:
                    skip -= 1
                    print(f"skipped string at {s:#x}", flush=True)
                    continue
                target = s
                for off in range(0, len(data), 0x100):
                    chunk = data[off:off + 0x100]
                    g.cmd(f"M{at + off:x},{len(chunk):x}:{chunk.hex()}")
                print(f"replacing string at {s:#x} with {lines} lines at {at:#x}", flush=True)
            else:
                continue
            g.cmd(f"P{REG_NAMES.index(reg):x}=" + struct.pack("<I", at).hex())
            swaps += 1
    finally:
        g.clear_break(renderer)
        g.detach()


if __name__ == "__main__":
    main()
