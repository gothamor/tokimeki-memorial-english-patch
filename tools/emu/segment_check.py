"""Check the extension segment in the running emulator's RAM (segment.py).

Usage:  python tools/emu/segment_check.py [--damage]

Prints the segment's header and whether its sum matches, the pool A halves'
bases in the allocator table, and the loader state. --damage flips a byte in
the segment's payload (to test that the next overlay load repairs it).
"""

from __future__ import annotations

import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
from gdbstub import Gdb  # noqa: E402
from tokipatch import segment  # noqa: E402


def main() -> None:
    g = Gdb()
    try:
        head = g.mem(segment.ADDR, segment.HEADER)
        magic, words, total, _ = struct.unpack("<4sIII", head)
        ok = False
        if magic == segment.MAGIC and 0 < words <= segment.CAPACITY // 4:
            body = g.mem(segment.ADDR + segment.HEADER, words * 4)
            ok = sum(struct.unpack(f"<{words}I", body)) & 0xFFFFFFFF == total
        print(f"segment: magic {magic!r}, {words} words, sum {'ok' if ok else 'BAD'}")
        state = g.mem(segment.LOADER_STATE, 1)[0]
        print(f"loader state {state}, main state {g.mem(0x800E7388, 1)[0]:#x}")
        if "--damage" in sys.argv:
            at = segment.ADDR + segment.HEADER + 0x40
            b = g.mem(at, 1)[0]
            g.cmd(f"M{at:08x},1:{b ^ 0x40:02x}")
            print(f"flipped a bit at {at:#010x}")
    finally:
        g.detach()


if __name__ == "__main__":
    main()
