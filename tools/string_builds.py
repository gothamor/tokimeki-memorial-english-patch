"""List the sentences the game's code assembles, with their buffers and English.

Usage:  python tools/string_builds.py FILE [--all] [--json OUT]

FILE is SLPM_86.053 or an overlay (CDROM/EXEDIR/X.EXN), read from extracted/.
For every stack buffer that strcpy/strcat/strncat build (game-internals §6m,
§10), prints the buffer (function, sp offset, room up to the next stack slot
the function uses), then each piece in the order the code appends it:

    0x80136aa8 strcpy  <value>
    0x80136ab8 strcat  0x0ce24 "{|}"           (月)
    ...

and the sentence as it reads now, with values shown as «·» and the reorder
templates of grammar.py applied. Pieces whose source isn't a string literal
in the file (a table entry, a name buffer) are <value>. The room is what a
copy_limit for the pieces may use (CodeBank); it's an upper bound: a buffer
that the code only reaches through another register could be smaller.
Without --all, only buffers with at least one translated literal are shown.
"""

from __future__ import annotations

import argparse
import json
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
from tokipatch import coderefs, font, grammar, script  # noqa: E402

CALLS = {0x800AE0F0: "strcpy", 0x800AE100: "strcat", 0x800AE110: "strncat", 0x800AE090: "strncpy"}
EXE = "SLPM_86.053"


def translations(path: str):
    """{offset: English} for one file, from every translation/*.json."""
    out = {}
    for f in sorted((ROOT / "translation").glob("*.json")):
        doc = json.loads(f.read_text(encoding="utf-8"))
        for s in doc.get("strings", []):
            if s["file"].upper().lstrip("/") == path:
                out[int(s["offset"], 0)] = s["text"]
        for b in doc.get("dialogue", []):
            if b["file"].upper().lstrip("/") == path:
                for line in b["lines"]:
                    if line["text"]:
                        out[int(line["offset"], 0)] = line["text"]
    return out


def setter(words, j, reg, stop):
    """The instruction index that last wrote `reg` before j (not before stop)."""
    for k in range(j - 1, max(stop, j - 24) - 1, -1):
        if reg in coderefs._regs(words[k])[1]:
            return k
    return None


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("file")
    ap.add_argument("--all", action="store_true")
    ap.add_argument("--json")
    args = ap.parse_args()
    path = args.file.upper().lstrip("/")
    data = (ROOT / "extracted" / path).read_bytes()
    base = 0x80040800 if path == EXE else 0x80132000
    words = struct.unpack_from(f"<{len(data) // 4}I", data)
    english = translations(path)
    code = coderefs.CodeIndex(data, base)

    # Function starts: addiu sp, sp, -N.
    starts = [i for i, w in enumerate(words) if w >> 16 == 0x27BD and w & 0x8000]
    buffers = {}
    for i, w in enumerate(words):
        if w >> 26 != 3:
            continue
        target = (base & 0xF0000000) | ((w & 0x3FFFFFF) << 2)
        if target not in CALLS:
            continue
        fn = max((s for s in starts if s <= i), default=0)
        k = setter(words, i + 2, 4, fn)              # a0, the delay slot included
        if k is None or words[k] >> 16 != 0x27A4:    # addiu a0, sp, X
            continue
        off = words[k] & 0xFFFF
        src = setter(words, i + 2, 5, fn)            # a1
        lit = None
        if src is not None and words[src] >> 26 in (0x09, 0x0D) and (words[src] >> 21) & 31 == 5:
            lui = setter(words, src, 5, fn)
            if lui is not None and words[lui] >> 26 == 0x0F:
                lo = words[src] & 0xFFFF
                addr = ((words[lui] & 0xFFFF) << 16) + (lo - 0x10000 if lo & 0x8000 and words[src] >> 26 == 0x09 else lo)
                if 0 <= addr - base < len(data):
                    lit = addr - base
        buffers.setdefault((fn, off), []).append((i, CALLS[target], lit))

    out = []
    for (fn, off), calls in sorted(buffers.items()):
        # Room: up to the next sp offset the function uses.
        end = min((s for s in starts if s > fn), default=len(words))
        used = {words[k] & 0xFFFF for k in range(fn, end)
                if (words[k] >> 21) & 31 == 29 and words[k] >> 26 in (0x09, 0x20, 0x21, 0x23, 0x24, 0x25, 0x28, 0x29, 0x2B)
                and not words[k] & 0x8000}
        frame = 0x10000 - (words[fn] & 0xFFFF)
        room = min([u for u in used if u > off] + [frame]) - off
        # A strcpy starts a new sentence in the same buffer.
        groups = []
        for call in calls:
            if call[1] in ("strcpy", "strncpy") or not groups:
                groups.append([])
            groups[-1].append(call)
        for group in groups:
            if args.all or any(lit is not None and lit in english for _, _, lit in group):
                out.append(show(group, fn, off, room, base, data, english))
    if args.json:
        Path(args.json).write_text(json.dumps(out, ensure_ascii=False, indent=1), encoding="utf-8")
    return 0


def show(calls, fn, off, room, base, data, english) -> dict:
    """Print one assembled sentence; return it as a dict."""
    if True:
        rows, sentence = [], b""
        for i, kind, lit in calls:
            if lit is None:
                rows.append({"at": f"{base + 4 * i:#010x}", "call": kind, "value": True})
                piece = "«·»".encode("utf-8")
            else:
                jp = script.decode(script.read_string(data, lit)) if data[lit] else ""
                en = english.get(lit)
                rows.append({"at": f"{base + 4 * i:#010x}", "call": kind, "offset": f"{lit:#07x}",
                             "original": jp, "text": en})
                piece = (en if en is not None else jp).encode("utf-8")
                piece = piece.replace(b"{|}", bytes([grammar.SEPARATOR])).replace(b"{=}", bytes([grammar.TEMPLATE]))
                for n in range(grammar.MAX_PIECES, 0, -1):
                    piece = piece.replace(f"{{${n}}}".encode(), bytes([grammar.PIECE + n - 1]))
            sentence = piece if kind in ("strcpy", "strncpy") else sentence + piece
        shown = grammar.reorder(sentence).decode("utf-8", "replace").replace("\n", " / ")
        entry = {"function": f"{base + 4 * fn:#010x}", "buffer": f"sp+{off:#x}", "room": room,
                 "pieces": rows, "reads": shown}
        print(f"{entry['function']} {entry['buffer']} (room {room} bytes)")
        for r in rows:
            if r.get("value"):
                print(f"  {r['at']} {r['call']:<7} <value>")
            else:
                text = json.dumps(r["text"], ensure_ascii=False) if r["text"] is not None else "(untranslated)"
                print(f"  {r['at']} {r['call']:<7} {r['offset']} {text}  ({r['original'].replace(chr(10), ' / ')})")
        print(f"  reads: {shown}\n")
        return entry


if __name__ == "__main__":
    sys.exit(main())
