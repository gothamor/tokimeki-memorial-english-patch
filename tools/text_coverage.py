"""Which translated strings were seen in the emulator, and what looked wrong.

Usage:  python tools/text_coverage.py [LOG ...] [--unseen NAME.json] [--json OUT]

Reads text traces (tools/emu/text_trace.py; default: every .emu/trace/*.jsonl)
and matches each drawn line against the translation as the patcher encodes
it (dialogue wrapped and split into display lines; a name code matches any
inserted name). Prints:
  - per translation file: strings seen / strings translated;
  - Japanese text that was drawn and matches no translation (untranslated
    screens), with the caller's address;
  - warnings: a dialogue line wider than the box (px, tokipatch/vwf.py), a
    monospaced string running off the screen's right edge, or a screen past
    its 384 glyph slots (render_glyph has three 128-slot VRAM columns; from
    slot 0x180 on it reuses the third column's places, so earlier glyphs
    would be overwritten).
--unseen NAME.json lists that file's strings no trace has shown yet.

A string counts as seen when any of its lines was drawn, so a box that
scrolled away before a screenshot still counts. Strings with identical
English all count when one is drawn.
"""

from __future__ import annotations

import argparse
import collections
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
from tokipatch import font, grammar, pairfont, patcher, renderer, script, text, vwf  # noqa: E402

BRACKETS = {"「".encode("shift_jis"), "『".encode("shift_jis"), "（".encode("shift_jis")}
CODES = set(script.CONTROL) - {script.LINE_BREAK, script.CHOICE}
MAX_SLOTS = 0x180                   # three glyph columns (game-internals §6a)
SCREEN_RIGHT = 160
SCREEN_BOTTOM = 120                 # add_text's y is from the centre too
BOX_PX = script.px_limit(script.MAX_CELLS)
NAME = rb"(?:[\x81-\x9f\xe0-\xea][\x40-\xfc]|[\xa0-\xfe]){0,16}"


def encoded_strings():
    """(json name, file, offset, encoded bytes) of every translated string."""
    pairs = font.PairEncoder()
    for path in sorted((ROOT / "translation").glob("*.json")):
        doc = json.loads(path.read_text(encoding="utf-8"))
        for s in doc.get("strings", []):
            try:
                if grammar.has_tokens(s["text"]) or grammar.FORMAT.search(s["original"]):
                    continue
                raw = (script.encode_english(s["text"], pairs)[0]
                       if s.get("encoding", "pairs") == "pairs" else text.encode(s["text"]))
            except ValueError:
                continue
            yield path.name, s["file"].upper().lstrip("/"), int(s["offset"], 0), raw
        for b in doc.get("dialogue", []):
            file = b["file"].upper().lstrip("/")
            for line in b["lines"]:
                if not line["text"]:
                    continue
                try:
                    raw = patcher.prepare_dialogue(file, int(line["offset"], 0), line["original"],
                                                   line["text"], pairs,
                                                   b.get("max_cells", script.MAX_CELLS))[0]
                except ValueError:
                    continue
                yield path.name, file, int(line["offset"], 0), raw


def display_lines(raw: bytes):
    """The pieces add_text gets: split at line breaks and choices, a speaker
    label prefix dropped."""
    raw = raw[script._label_len(raw):]
    return [p for p in re.split(rb"[ q]", raw) if p]


def line_pattern(line: bytes):
    """A display line as a regex: each name code matches an inserted name."""
    pieces = re.split(rb"[" + re.escape(bytes(sorted(CODES))) + rb"]", line)
    return re.compile(rb"\A" + NAME.join(re.escape(c) for c in pieces) + rb"\Z", re.S)


def build_index():
    """{longest literal chunk: [(key, regex)]} and {key: (json, file, offset)}."""
    index, strings, nlines = collections.defaultdict(list), {}, {}
    for name, file, offset, raw in encoded_strings():
        key = (name, file, offset)
        strings[key] = raw
        lines = display_lines(raw)
        nlines[key] = len(lines)
        for number, line in enumerate(lines):
            chunks = re.split(rb"[" + re.escape(bytes(sorted(CODES))) + rb"]", line)
            chunks = [c for c in chunks if c]
            if not chunks:
                continue
            pattern = line_pattern(line)
            index[max(chunks, key=len)].append((key, number, pattern))
    return index, strings, nlines


CLOSING = {"）".encode("shift_jis"), "」".encode("shift_jis"), "』".encode("shift_jis")}


def strip_brackets(raw: bytes) -> bytes:
    """The bracket the game draws before a line, and the one after a thought."""
    if raw[:2] in BRACKETS:
        raw = raw[2:]
    if len(raw) >= 2 and raw[-2:] in CLOSING and (len(raw) == 2 or raw[-3] >= 0xA0 or raw[-4] < 0x81):
        raw = raw[:-2]
    return raw.rstrip(b" ")


def readable(raw: bytes) -> str:
    out, i = [], 0
    while i < len(raw):
        b = raw[i]
        if b >= 0xA0:
            out.append("" if b == ord(vwf.PAD) | 0x80 else pairfont.char(b & 0x7F))
            i += 1
        elif (0x81 <= b <= 0x9F or 0xE0 <= b <= 0xEA) and i + 1 < len(raw):
            try:
                out.append(raw[i:i + 2].decode("shift_jis"))
            except UnicodeDecodeError:
                out.append("?")
            i += 2
        else:
            out.append(f"\\x{b:02x}")
            i += 1
    return "".join(out)


def attribute(matched, nlines):
    """The strings one trace showed. A string counts when every one of its
    display lines was drawn. Short common lines ("Yeah.") match strings in
    many files: such a string counts only if its file also had a line that
    matched that file alone in this trace."""
    lines_seen = collections.defaultdict(set)
    sole_files = set()
    for hits in matched:
        for key, number in hits:
            lines_seen[key].add(number)
        files = {key[0] for key, _ in hits}
        if len(files) == 1:
            sole_files |= files
    out = set()
    for key, numbers in lines_seen.items():
        if len(numbers) < nlines[key]:
            continue
        if key[0] in sole_files:
            out.add(key)
    return out


def is_dialogue(ra: int) -> bool:
    return any(lo <= ra < hi for lo, hi in renderer.DIALOGUE)


class Result:
    """What a set of traces showed (analyze)."""

    def __init__(self):
        self.seen, self.untranslated, self.warnings = set(), collections.Counter(), collections.Counter()
        self.offscreen = collections.Counter()
        self.drawn = 0


def analyze(logs, built) -> Result:
    """Match traces (paths) against an index from build_index()."""
    index, strings, nlines = built
    res = Result()
    seen, untranslated, warnings, offscreen = res.seen, res.untranslated, res.warnings, res.offscreen
    drawn = 0
    for log in logs:
        matched = []                    # per drawn line: {(string key, line number)}
        for line in log.read_text(encoding="utf-8").splitlines():
            if not line.strip():
                continue
            e = json.loads(line)
            raw = bytes.fromhex(e["raw"])
            if not raw:
                continue
            drawn += 1
            ra = int(e["ra"], 16)
            body = strip_brackets(raw)
            hits = set()
            for i in range(len(body)):
                for j in range(i + 1, min(len(body), i + 64) + 1):
                    for key, number, pattern in index.get(body[i:j], ()):
                        if pattern.match(body):
                            hits.add((key, number))
            matched.append(hits)
            shown = readable(raw)
            # A short kana-only line is a name (the player's, as a label),
            # also with the honorific the game adds (君, さん, ちゃん).
            bare = re.sub("(君|さん|ちゃん)$", "", shown.strip())
            japanese = re.findall("[぀-ヿ一-鿿]", bare)
            if not hits and japanese and not (len(japanese) <= 6 and not re.search("[一-鿿]", bare)):
                off = e["x"] <= -SCREEN_RIGHT or abs(e["y"]) > SCREEN_BOTTOM
                (offscreen if off else untranslated)[(shown, e["ra"])] += 1
            codes = len(raw) // 2
            if e.get("slots", 0) + codes > MAX_SLOTS:
                warnings[(f"glyph slots {e['slots']}+{codes} > {MAX_SLOTS}", shown)] += 1
            if is_dialogue(ra):
                try:
                    px = vwf.extent(body if len(body) % 2 == 0 else body + b"\xa3")
                except ValueError:      # bytes no font has: garbage drawn
                    warnings[("unreadable bytes in a dialogue line", shown)] += 1
                    continue
                if px > BOX_PX:
                    warnings[(f"dialogue line {px} px > {BOX_PX}", shown)] += 1
            elif e["x"] > -SCREEN_RIGHT and e["x"] + 14 * codes > SCREEN_RIGHT:
                warnings[(f"runs off screen: x {e['x']} + {14 * codes} px", shown)] += 1
        seen |= attribute(matched, nlines)

    res.drawn = drawn
    return res


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("logs", nargs="*")
    ap.add_argument("--unseen")
    ap.add_argument("--json")
    args = ap.parse_args()
    logs = [Path(p) for p in args.logs] or sorted((ROOT / ".emu" / "trace").glob("*.jsonl"))
    built = build_index()
    index, strings, nlines = built
    total = collections.Counter(k[0] for k in strings)
    res = analyze(logs, built)
    seen, untranslated, warnings, offscreen, drawn = res.seen, res.untranslated, res.warnings, res.offscreen, res.drawn
    per = collections.Counter(k[0] for k in seen)
    if not drawn:
        print("no traces")
    print(f"{drawn} strings drawn in {len(logs)} trace(s); {len(seen)} translated strings seen")
    for name in sorted(total):
        if per[name]:
            print(f"  {name:28} {per[name]:5} / {total[name]:5}  ({100 * per[name] / total[name]:.0f}%)")
    if untranslated:
        print("\nJapanese text drawn that matches no translation:")
        for (shown, ra), n in untranslated.most_common(60):
            print(f"  {n:3}x  ra {ra}  {shown}")
    if offscreen:
        print("\nDrawn off screen (not visible, e.g. menu titles in this menu mode):")
        for (shown, ra), n in offscreen.most_common(20):
            print(f"  {n:3}x  ra {ra}  {shown}")
    if warnings:
        print("\nWarnings:")
        for (what, shown), n in warnings.most_common(60):
            print(f"  {n:3}x  {what}: {shown}")
    if args.unseen:
        print(f"\nNot seen yet in {args.unseen}:")
        for key in sorted(k for k in strings if k[0] == args.unseen and k not in seen):
            print(f"  {key[1]} {key[2]:#07x}  {readable(strings[key])[:70]}")
    if args.json:
        Path(args.json).write_text(json.dumps({
            "seen": sorted(f"{k[1]}@{k[2]:#x}" for k in seen),
            "per_file": {n: [per[n], total[n]] for n in total},
            "untranslated": [s for (s, _), _ in untranslated.most_common()],
        }, ensure_ascii=False, indent=1), encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
