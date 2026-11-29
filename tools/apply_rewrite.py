"""Put rewritten English into a translation file, in place.

Usage:
  python tools/apply_rewrite.py translation/FILE.json TABLE.json [--file=CDROM/DIR/X.BIN] [--exact]

TABLE.json is English only, keyed by the string's offset in its disc file:
{"0x3104": "No sign of {G} yet.", ...}. Each key must name exactly one
`dialogue` line of the translation file (with several `dialogue` blocks
whose offsets overlap, pick the block with --file=). Only those lines'
"text" values change; the file's own formatting, its other blocks, its
`strings`/`bytes`/`images` entries and its description stay byte for byte
as they were. The script checks that by parsing the result.

Without --exact, every other line of the block with the same Japanese and
the same old English gets the same new English, so a stock line repeated
across sections (the date openers, "I'll give you a call.") changes
everywhere at once and `share_identical` keeps storing it once. If the
table gives two copies of the same line different English, the other
copies would be ambiguous: it refuses and names them (list every copy, or
use --exact).

Used for the natural-English rewrite (docs/style-guide.md). The table can
stay in the scratchpad or extracted/: it holds no Japanese. Run
`python tools/draft.py --check translation/FILE.json` afterwards.
"""

from __future__ import annotations

import json
import re
import sys

OFF = re.compile(r'"offset":\s*"(0x[0-9a-fA-F]+)"')
TEXT = re.compile(r'"text":\s*("(?:[^"\\]|\\.)*")')


def apply(raw: str, table: dict, block_file: str | None = None, exact: bool = False):
    """Return (new raw text, number of lines set) or raise ValueError."""
    t = {int(k, 16): v for k, v in table.items()}
    d = json.loads(raw)
    if block_file is None and len(d.get("dialogue", [])) == 1:
        # One dialogue block: scope to it, so a `strings` entry that happens to
        # share an offset with a dialogue line is never touched.
        block_file = d["dialogue"][0]["file"]
    blocks = [b for b in d.get("dialogue", [])
              if block_file is None or b["file"].upper() == block_file.upper()]
    if block_file and len(blocks) != 1:
        raise ValueError(f"{block_file}: {len(blocks)} blocks")
    lines = [l for b in blocks for l in b["lines"]]
    count: dict = {}
    for l in lines:
        o = int(l["offset"], 16)
        count[o] = count.get(o, 0) + 1
    if not exact:
        old = {int(l["offset"], 16): (l["original"], l.get("text", "")) for l in lines}
        by: dict = {}
        for l in lines:
            by.setdefault((l["original"], l.get("text", "")), []).append(int(l["offset"], 16))
        extra = {}
        conflicts = []
        for o, v in t.items():
            for o2 in by.get(old.get(o), []):
                if o2 not in t:
                    if o2 in extra and extra[o2] != v:
                        conflicts.append(o2)
                    extra[o2] = v
        if conflicts:
            # The table gives the same Japanese (with the same old English)
            # different new English at different offsets: which one the
            # other copies should get is ambiguous. List them, or use --exact.
            raise ValueError("the table gives different English to copies of the same line; "
                             "list every copy or use --exact: "
                             + " ".join(f"{o:#x}" for o in sorted(set(conflicts))))
        t.update(extra)
    for o in t:
        if count.get(o) != 1:
            raise ValueError(f"offset {o:#x}: {count.get(o, 0)} dialogue lines"
                             + ("" if block_file else " (use --file= to pick a block)"))
    lo, hi = 0, len(raw)
    if block_file:
        # Search from the "dialogue" key: a `strings` entry before it can
        # name the same disc file (the EXE's).
        fm = re.compile(r'"file":\s*"' + re.escape(blocks[0]["file"]) + '"').search(
            raw, raw.index('"dialogue"'))
        lo = fm.start()
        nf = re.compile(r'"file":\s*"').search(raw, fm.end())
        hi = nf.start() if nf else len(raw)
    out, pos, n = [], 0, 0
    for m in OFF.finditer(raw, lo, hi):
        if int(m.group(1), 16) not in t:
            continue
        tm = TEXT.search(raw, m.end())
        nxt = OFF.search(raw, m.end())
        if not tm or (nxt and tm.start() > nxt.start()) or tm.start() > hi:
            continue
        out.append(raw[pos:tm.start(1)])
        out.append(json.dumps(t[int(m.group(1), 16)], ensure_ascii=False))
        pos = tm.end(1)
        n += 1
    out.append(raw[pos:])
    new = "".join(out)
    for l in lines:
        o = int(l["offset"], 16)
        if o in t:
            l["text"] = t[o]
    if json.loads(new) != d:
        raise ValueError("unexpected change (an offset also used outside this block?)")
    return new, n


def main() -> None:
    sys.stdout.reconfigure(encoding="utf-8")
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    if len(args) != 2:
        sys.exit(__doc__)
    block = next((a.split("=", 1)[1] for a in sys.argv if a.startswith("--file=")), None)
    path, tab = args
    raw = open(path, encoding="utf-8", newline="").read()
    table = json.load(open(tab, encoding="utf-8"))
    try:
        new, n = apply(raw, table, block, "--exact" in sys.argv)
    except ValueError as e:
        sys.exit(f"{path}: {e}")
    open(path, "w", encoding="utf-8", newline="").write(new)
    print(f"{path}: {n} line(s) set ({len(table)} in the table)")


if __name__ == "__main__":
    main()
