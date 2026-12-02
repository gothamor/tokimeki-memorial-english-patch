"""Compare the native port's scene traces with DuckStation's (docs/native-port.md "P6").

Usage:  python tools/emu/compare_traces.py [NAME ...] [--diff] [--min-ratio R]

For each scene with both traces (.emu/trace/scene_NAME.jsonl from DuckStation,
.emu/trace/native/scene_NAME.jsonl from `scene.py run --native`), lines up the
strings drawn, in order, by their raw bytes (difflib), and prints per scene:
DuckStation's count, the native count, how many of DuckStation's strings the
native run drew in the same order, that share, and how many of those were
drawn at another x/y or attribute (which chance doesn't explain). Both traces must come from
the same build (scene.py --build b6 --state .emu/savestates_backup/b6_sunday_0423.sav
is byte-identical to the current English patch); wording alone otherwise looks
like a mismatch.

The native run keeps pressing past DuckStation's presses (scene.py), so extra
strings at its end are expected; what matters is DuckStation's strings missing
natively. --diff prints those, and the native strings in their place, decoded.
Random choices (who arrives first, which remark) and presses landing in a
load differ by design (docs/native-port.md "Comparing a scene").
"""

from __future__ import annotations

import difflib
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TRACES = ROOT / ".emu" / "trace"


def load(path: Path):
    out = []
    for line in path.read_text(encoding="utf-8").splitlines():
        if line.strip():
            out.append(json.loads(line))
    return out


def decode(h: str) -> str:
    """Pairs (0xA0-0xFE: two letters per code are already split by the
    hook, one byte one letter here), the '#' pad dropped, Shift-JIS otherwise."""
    b = bytes.fromhex(h)
    out, i = [], 0
    while i < len(b):
        c = b[i]
        if 0xA0 <= c <= 0xFE:
            out.append("" if c == 0xA3 else ("—" if c == 0xE0 else chr(c - 0x80)))
            i += 1
        elif c >= 0x81 and i + 1 < len(b):
            try:
                out.append(b[i:i + 2].decode("cp932"))
            except UnicodeDecodeError:
                out.append("?")
            i += 2
        else:
            out.append(f"<{c:02x}>")
            i += 1
    return "".join(out)


def compare(name: str, diff: bool):
    ds_path = TRACES / f"scene_{name}.jsonl"
    nat_path = TRACES / "native" / f"scene_{name}.jsonl"
    if not ds_path.exists() or not nat_path.exists():
        return None
    ds_rec, nat_rec = load(ds_path), load(nat_path)
    ds, nat = [r["raw"] for r in ds_rec], [r["raw"] for r in nat_rec]
    sm = difflib.SequenceMatcher(None, ds, nat, autojunk=False)
    matched = sum(b.size for b in sm.get_matching_blocks())
    ratio = matched / len(ds) if ds else 1.0
    # Where the matched strings were drawn: the same text at another place
    # or in another colour would be the port's fault, not chance.
    moved = []
    for b in sm.get_matching_blocks():
        for k in range(b.size):
            a, n = ds_rec[b.a + k], nat_rec[b.b + k]
            if (a["x"], a["y"], a["attr"]) != (n["x"], n["y"], n["attr"]):
                moved.append((a, n))
    print(f"{name:26} DuckStation {len(ds):4}  native {len(nat):4}  in order {matched:4}  {ratio:6.1%}"
          f"  elsewhere {len(moved)}")
    if diff:
        for a, n in moved[:6]:
            print(f"    @ {decode(a['raw'])[:60]}: ({a['x']},{a['y']},{a['attr']}) native ({n['x']},{n['y']},{n['attr']})")
    if diff:
        for tag, i1, i2, j1, j2 in sm.get_opcodes():
            if tag == "equal" or i1 == i2:
                continue          # native-only strings (it pressed on) aren't missing
            for k in range(i1, i2):
                print(f"    - {decode(ds[k])[:100]}")
            for k in range(j1, min(j2, j1 + 6)):
                print(f"    + {decode(nat[k])[:100]}")
    return ratio


def main() -> int:
    args = sys.argv[1:]
    diff = "--diff" in args
    min_ratio = 0.0
    if "--min-ratio" in args:
        i = args.index("--min-ratio")
        min_ratio = float(args[i + 1])
        del args[i:i + 2]
    names = [a for a in args if not a.startswith("--")]
    if not names:
        names = sorted(p.stem[len("scene_"):] for p in (TRACES / "native").glob("scene_*.jsonl"))
    low = []
    for n in names:
        r = compare(n, diff)
        if r is None:
            print(f"{n:26} (no {'DuckStation' if not (TRACES / f'scene_{n}.jsonl').exists() else 'native'} trace)")
        elif r < min_ratio:
            low.append(n)
    if low:
        print(f"below {min_ratio:.0%}: {', '.join(low)}")
    return 1 if low else 0


if __name__ == "__main__":
    sys.exit(main())
