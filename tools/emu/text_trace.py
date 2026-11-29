"""Record every string the game draws, in the isolated emulator.

Usage:  python tools/emu/text_trace.py SECONDS [--out .emu/trace/NAME.jsonl] [--wait S]
            [--delay S]

Sets an execution breakpoint on add_text (0x8004E788, game-internals §6a),
which every screen calls once per string or display line when it appears
(9 calls in 25 s of a played week: cheap), and appends one JSON line per
call: time, x, y, attribute, the caller's return address, the glyph slots
already used on the screen (0x800B3F62, at most 128) and the bytes drawn
(hex, up to the NUL). Drive the game meanwhile (drive.ps1, a forcer, by
hand). `tools/text_coverage.py` turns the logs into a coverage report.

The GDB stub takes one client: when a forcer (force_*.py) holds it, the
tracer waits up to --wait seconds (default 600) for it to let go. Start the
tracer with --delay (seconds before the first try) when it starts together
with a run script, so the forcer connects first. Like the forcers, it only reads RAM.
"""

from __future__ import annotations

import json
import socket
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from gdbstub import Gdb  # noqa: E402

ADD_TEXT = 0x8004E788
SLOTS = 0x800B3F62
MAX_BYTES = 640


def connect(wait: float) -> Gdb:
    t0 = time.time()
    while True:
        try:
            return Gdb(retries=4)
        except ConnectionError:
            if time.time() - t0 > wait:
                raise
            time.sleep(1)


def main() -> None:
    args = sys.argv[1:]
    opts = {"--out": None, "--wait": "600", "--delay": "0"}
    for opt in list(opts):
        if opt in args:
            i = args.index(opt)
            opts[opt] = args[i + 1]
            del args[i:i + 2]
    if len(args) != 1:
        sys.exit(__doc__)
    seconds = float(args[0])
    out = Path(opts["--out"] or f".emu/trace/{time.strftime('%Y%m%d-%H%M%S')}.jsonl")
    out.parent.mkdir(parents=True, exist_ok=True)

    time.sleep(float(opts["--delay"]))
    g = connect(float(opts["--wait"]))
    print(f"tracing add_text for {seconds:.0f}s -> {out}", flush=True)
    t0 = time.time()
    hits = trace(g, out, lambda: time.time() - t0 > seconds)
    print(f"done: {hits} string(s)", flush=True)


def trace(g: Gdb, out: Path, stop) -> int:
    """Log add_text calls to `out` until stop() is true; detaches `g`."""
    s32 = lambda v: v - (1 << 32) if v & 0x80000000 else v
    g.break_at(ADD_TEXT)
    t0, hits = time.time(), 0
    try:
        with open(out, "a", encoding="utf-8") as log:
            while True:
                g._send("c")
                while True:
                    try:
                        g.sock.settimeout(1.0)
                        g._recv()
                        break
                    except socket.timeout:
                        if stop():
                            g.sock.settimeout(5)
                            g.interrupt()
                            return hits
                g.sock.settimeout(5)
                try:
                    r = g.regs()
                    end = min(r["a3"] + MAX_BYTES, 0x80200000)
                    raw = g.mem(r["a3"], end - r["a3"]) if 0x80000000 <= r["a3"] < 0x80200000 else b""
                    slots = int.from_bytes(g.mem(SLOTS, 2), "little", signed=True)
                except ValueError:          # a garbled reply (another client on the stub?)
                    print("skipped a garbled reply", flush=True)
                    continue
                raw = raw.split(b"\0", 1)[0]
                log.write(json.dumps({
                    "t": round(time.time() - t0, 2), "x": s32(r["a0"]), "y": s32(r["a1"]),
                    "attr": r["a2"] & 0xFF, "ra": f"{r['ra']:08x}", "ptr": f"{r['a3']:08x}",
                    "slots": slots, "raw": raw.hex()}) + "\n")
                log.flush()
                hits += 1
                if stop():
                    return hits
    finally:
        try:
            g.clear_break(ADD_TEXT)
        finally:
            g.detach()


if __name__ == "__main__":
    main()
