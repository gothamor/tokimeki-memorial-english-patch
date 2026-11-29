"""Where the code loads each disc file from: read calls, tables, constants.

Usage:
  python tools/lba_map.py                     summary
  python tools/lba_map.py FILE [FILE ...]     per file: every read and reference
  python tools/lba_map.py --unresolved        read calls whose LBA isn't a constant
  python tools/lba_map.py --buffers [CODE]    read buffers per code file

FILE is a disc path such as SERIFU/EVENT_FU.BIN (CDROM/ optional). Reads
extracted/ (tools/extract.py) and tokipatch/loadmap.py's static scan; see
game-internals §12.
"""

from __future__ import annotations

import collections
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
from tokipatch import loadmap  # noqa: E402

EX = ROOT / "extracted"


def disc_files():
    out = []
    for line in (EX / "files.tsv").read_text(encoding="utf-8").splitlines():
        lba, size, path = line.split("\t")
        if int(size) and path != "CDROM":
            out.append((int(lba), int(size), path))
    return out


def load():
    exe = (EX / "SLPM_86.053").read_bytes()
    overlays = {p.name: p.read_bytes() for p in (EX / "CDROM" / "EXEDIR").glob("*.EXN")}
    files = disc_files()
    m = loadmap.scan(loadmap.code_files(exe, overlays), (lba for lba, _, _ in files))
    return files, m


def fmt(s):
    if s is None:
        return "?"
    return f"{s.value:#x}" if s.value > 0xFFFF else str(s.value)


def main() -> int:
    files, m = load()
    args = sys.argv[1:]
    sectors = {p: (lba, (size + 2047) // 2048) for lba, size, p in files}

    def owner(lba):
        for f_lba, size, p in files:
            if f_lba <= lba < f_lba + max(1, (size + 2047) // 2048):
                return p, lba - f_lba
        return None, None

    if "--unresolved" in args:
        for r in m.unresolved():
            print(f"{r.code:14} {r.call:#010x}  count {fmt(r.count)}  buffer {fmt(r.buffer)}")
        return 0
    if "--buffers" in args:
        want = [a for a in args if not a.startswith("--")]
        per = collections.defaultdict(lambda: collections.defaultdict(set))
        for r in m.reads:
            if r.buffer and r.lba and (not want or r.code in want):
                p, _ = owner(r.lba.value)
                per[r.code][r.buffer.value].add(f"{p}" + (f"x{r.count.value}" if r.count else ""))
        for code, bufs in sorted(per.items()):
            print(code)
            for b, names in sorted(bufs.items()):
                shown = sorted(names)
                print(f"  {b:#010x}  {len(shown):3} file(s)  {', '.join(shown[:4])}{' ...' if len(shown) > 4 else ''}")
        return 0
    if args:
        for a in args:
            path = a.upper().lstrip("/")
            if not path.startswith("CDROM/") and path not in sectors:
                path = "CDROM/" + path
            if path not in sectors:
                print(f"{a}: not on the disc")
                continue
            lba, n = sectors[path]
            print(f"{path}: LBA {lba}, {n} sector(s)")
            for r in m.sites(lba, n):
                part = r.lba.value - lba
                print(f"  read  {r.code:14} {r.call:#010x}  lba {fmt(r.lba)}"
                      f"{'+' + str(part) if part else ''} ({r.lba.kind} at {r.lba.at:#x})"
                      f"  count {fmt(r.count)}  buffer {fmt(r.buffer)}")
            for c in m.constants.get(lba, []):
                print(f"  other {c.code:14} {c.at:#010x}  {c.kind}")
        return 0

    resolved = [r for r in m.reads if r.lba]
    print(f"{len(m.reads)} read calls; {len(resolved)} with a constant LBA, "
          f"{sum(1 for r in resolved if r.count)} also a constant count, "
          f"{sum(1 for r in resolved if r.buffer)} also a constant buffer")
    hit = collections.Counter()
    other = collections.Counter()
    total = collections.Counter()
    for lba, size, p in files:
        d = p.rsplit("/", 1)[0] if "/" in p else "."
        total[d] += 1
        n = (size + 2047) // 2048
        if m.sites(lba, n):
            hit[d] += 1
        if m.constants.get(lba):
            other[d] += 1
    print(f"{'directory':20} {'files':>5} {'read':>5} {'other':>6}   (files read by a call / with other references)")
    for d, n in total.most_common():
        print(f"{d:20} {n:5} {hit[d]:5} {other[d]:6}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
