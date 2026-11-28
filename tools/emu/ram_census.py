"""RAM census: find main-RAM regions the game never writes (isolated emulator).

Usage:
  python tools/emu/ram_census.py dump NAME
      Halt the emulator, save its 2 MB of RAM to .emu/census/NAME.bin, resume.
  python tools/emu/ram_census.py analyze [--min KB] [NAME ...]
      Over the saved dumps (all of them by default), list runs of at least
      --min KB (default 4) that are zero in every dump, and runs that hold
      the same bytes in every dump.
  python tools/emu/ram_census.py canary START END [START END ...]
      Fill each range with a pattern derived from the address (so a write of
      zeros, 0xFF or a copied block can't leave it looking intact) and resume.
  python tools/emu/ram_census.py check START END [START END ...]
      Compare each range with the pattern and list every byte run that was
      changed since `canary`, then resume.

Plan (docs/game-internals.md, "RAM map"): `dump` at many points across game
modes to find candidates, `canary` the candidates, play through as many modes
as possible, then `check`. A region that keeps its canary through every mode,
and that no code builds an address in (static check), is a candidate for new
code or data. Only use the harness's own emulator and test cards.
"""

from __future__ import annotations

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from gdbstub import Gdb  # noqa: E402

RAM, SIZE = 0x80000000, 0x200000
OUT = Path(".emu/census")


def pattern(start: int, end: int) -> bytes:
    """Bytes no game routine is likely to write: a hash of each byte's address."""
    out = bytearray()
    for a in range(start, end):
        x = (a * 2654435761) & 0xFFFFFFFF
        out.append((x >> 24) ^ (x >> 11) & 0xFF)
    return bytes(out)


def write(g: Gdb, addr: int, data: bytes) -> None:
    for off in range(0, len(data), 0x200):
        chunk = data[off:off + 0x200]
        reply = g.cmd(f"M{addr + off:x},{len(chunk):x}:{chunk.hex()}")
        if reply != "OK":
            raise RuntimeError(f"write at {addr + off:#x} failed: {reply}")


def runs(flags, min_len: int):
    """(start, end) runs of True of at least min_len entries."""
    out, start = [], None
    for i, f in enumerate(list(flags) + [False]):
        if f and start is None:
            start = i
        elif not f and start is not None:
            if i - start >= min_len:
                out.append((start, i))
            start = None
    return out


def ranges(args):
    vals = [int(a, 0) for a in args]
    if not vals or len(vals) % 2:
        sys.exit("give START END pairs")
    return list(zip(vals[::2], vals[1::2]))


def main() -> None:
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    cmd, args = sys.argv[1], sys.argv[2:]
    if cmd == "dump":
        OUT.mkdir(parents=True, exist_ok=True)
        g = Gdb()
        data = g.mem(RAM, SIZE)
        g.detach()
        (OUT / f"{args[0]}.bin").write_bytes(data)
        print(f"saved {OUT / (args[0] + '.bin')}")
    elif cmd == "analyze":
        min_kb = 4
        if "--min" in args:
            i = args.index("--min")
            min_kb = int(args[i + 1])
            del args[i:i + 2]
        files = [OUT / f"{n}.bin" for n in args] if args else sorted(OUT.glob("*.bin"))
        dumps = [f.read_bytes() for f in files]
        print(f"{len(dumps)} dumps: {', '.join(f.stem for f in files)}")
        block = 256                      # analyse in 256-byte blocks
        n = SIZE // block
        zero = [all(not any(d[i * block:(i + 1) * block]) for d in dumps) for i in range(n)]
        same = [all(d[i * block:(i + 1) * block] == dumps[0][i * block:(i + 1) * block]
                    for d in dumps[1:]) for i in range(n)]
        need = min_kb * 1024 // block
        print(f"zero in every dump (>= {min_kb} KB):")
        for s, e in runs(zero, need):
            print(f"  {RAM + s * block:#010x}-{RAM + e * block:#010x}  {(e - s) * block // 1024} KB")
        print(f"unchanged across dumps, not zero (>= {min_kb} KB):")
        for s, e in runs([a and not b for a, b in zip(same, zero)], need):
            print(f"  {RAM + s * block:#010x}-{RAM + e * block:#010x}  {(e - s) * block // 1024} KB")
    elif cmd == "canary":
        g = Gdb()
        for s, e in ranges(args):
            write(g, s, pattern(s, e))
            print(f"canary {s:#010x}-{e:#010x} ({e - s} bytes)")
        g.detach()
    elif cmd == "check":
        g = Gdb()
        for s, e in ranges(args):
            data, want = g.mem(s, e - s), pattern(s, e)
            bad = runs([a != b for a, b in zip(data, want)], 1)
            if not bad:
                print(f"{s:#010x}-{e:#010x}: intact")
                continue
            print(f"{s:#010x}-{e:#010x}: {sum(b - a for a, b in bad)} bytes changed in {len(bad)} runs")
            for a, b in bad[:40]:
                print(f"  {s + a:#010x}-{s + b:#010x} ({b - a} bytes)")
        g.detach()
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
