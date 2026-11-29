"""Style lint for dialogue translations: warnings, never errors.

Usage:
  python tools/style_lint.py translation/walk_home.json [...]   # every warning + summary
  python tools/style_lint.py --summary translation/foo.json     # summary only
  python tools/style_lint.py --all                               # one row per translation/*.json

It looks at every `dialogue` line that has a `text` (strings entries,
graphics and code are ignored) and flags what makes English read like a
line-by-line gloss of the Japanese (docs/style-guide.md):

- ellipsis: the English has "..." or "…";
- stutter: a stuttered word like "I-is" (regex \\b([A-Za-z])-\\1, any case);
- huh: the word "huh";
- stock: a stock phrase ("well then", "I see", "is that so", "it seems",
  "excuse me", "I'm in your hands", "so then", "I suppose");
- copied breaks: the English has manual line breaks and exactly as many
  lines as the Japanese, in a string whose lines are free
  (tokipatch/timing.fixed_lines is None). The patcher wraps free strings
  at spaces, so breaks that only mirror the Japanese should go; a break
  that marks a real beat may stay;
- name at line end: a line (or {q} option) ends on a name code such as
  {G} with no punctuation after it, in files drawn proportionally
  (timing.proportional). Choice and reply lists are skipped;
- honorific: the Japanese has 君/くん/さん/ちゃん/先輩 right after a
  character's name or a person name code ({G} {P} {p} {F} {m} {Y}), and
  the English has fewer -kun/-san/-chan/-senpai (or "senpai") than that.

Each warning prints the offset and the English only, never the Japanese
(AGENTS.md rule 9). The summary gives, per file, the number of strings and
the share of strings with each warning. The exit code is always 0.

`tools/draft.py --check` prints the same summary for the file it checks.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path
from typing import Dict, Iterable, List, Tuple

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
from tokipatch import timing  # noqa: E402

KINDS = ("ellipsis", "stutter", "huh", "stock", "breaks", "name-end", "honorific")
HEADERS = {"ellipsis": "...", "stutter": "stutter", "huh": "huh", "stock": "stock",
           "breaks": "copied-br", "name-end": "name-end", "honorific": "honorif"}

ELLIPSIS = re.compile(r"\.\.\.|…")
STUTTER = re.compile(r"\b([A-Za-z])-\1", re.I)
HUH = re.compile(r"\bhuh\b", re.I)
STOCK_PHRASES = ("well then", "I see", "is that so", "it seems", "excuse me",
                 "I'm in your hands", "so then", "I suppose")
STOCK = re.compile(r"\b(" + "|".join(re.escape(p).replace("'", "['’]") for p in STOCK_PHRASES)
                   + r")\b", re.I)

LABEL = re.compile(r"^\{[><+-][^}]*\}")       # speaker label prefix
NAME_CODE = re.compile(r"\{[GPMSOWAYFpm]\}")  # every name code (draft.NAME_CODE)
NAME_END = re.compile(r"(" + NAME_CODE.pattern + r")\s*$")
PERSON_CODE = r"\{[GPpFmY]\}"                 # codes that insert a person's name
# Japanese names that take an honorific in the script (family and given
# names of the cast). Longest first so 伊集院 wins over shorter matches.
JP_NAMES = sorted("""
藤崎 詩織 早乙女 好雄 優美 片桐 彩子 清川 望 如月 未緒 紐緒 結奈 虹野 沙希
伊集院 レイ 古式 ゆかり 鏡 魅羅 美樹原 愛 朝日奈 夕子 館林 見晴 外井
""".split(), key=len, reverse=True)
HONORIFIC_JP = re.compile(r"(?:(?:" + "|".join(JP_NAMES) + r")+|" + PERSON_CODE
                          + r")(?:君|くん|さん|ちゃん|先輩)")
HONORIFIC_EN = re.compile(r"-(?:kun|san|chan|senpai|sama)\b|\bsenpai\b", re.I)


@dataclass
class Stats:
    name: str
    strings: int = 0
    free: int = 0            # strings whose lines are free (the base of "breaks")
    counts: Dict[str, int] = field(default_factory=lambda: dict.fromkeys(KINDS, 0))

    def add(self, other: "Stats"):
        self.strings += other.strings
        self.free += other.free
        for k in KINDS:
            self.counts[k] += other.counts[k]

    def rate(self, kind: str) -> float:
        base = self.free if kind == "breaks" else self.strings
        return 100.0 * self.counts[kind] / base if base else 0.0


def lint_line(file: str, offset: int, original: str, text: str) -> List[Tuple[str, str]]:
    """[(kind, message)] for one dialogue string."""
    out = []
    body = LABEL.sub("", text)
    jp = LABEL.sub("", original)
    if ELLIPSIS.search(body):
        out.append(("ellipsis", "ellipsis"))
    m = STUTTER.search(body)
    if m:
        out.append(("stutter", f"stutter {body[m.start():m.end() + 6].split()[0]!r}"))
    if HUH.search(body):
        out.append(("huh", "'huh'"))
    stock = sorted({m.group(1).lower() for m in STOCK.finditer(body)})
    if stock:
        out.append(("stock", "stock phrase " + ", ".join(repr(s) for s in stock)))
    en_breaks = body.rstrip("\n").count("\n")
    if en_breaks and timing.fixed_lines(file, offset, original) is None:
        if en_breaks == jp.rstrip("\n").count("\n"):
            out.append(("breaks", f"{en_breaks + 1} lines, breaks as in the Japanese"))
    choice = "{q}" in original or "{n}" in original or (_short(file), offset) in timing.CHOICES
    if timing.proportional(file) and not choice:
        for ln in body.split("\n"):
            m = NAME_END.search(ln)
            if m:
                out.append(("name-end", f"line ends on {m.group(1)} without punctuation"))
                break
    need = len(HONORIFIC_JP.findall(jp))
    if need and len(HONORIFIC_EN.findall(body)) < need:
        out.append(("honorific", f"Japanese has {need} honorific(s) after a name"))
    return out


def _short(file: str) -> str:
    return timing._short(file)


def lines_of(doc: dict) -> Iterable[Tuple[str, int, str, str]]:
    for block in doc.get("dialogue", []):
        for x in block["lines"]:
            if x.get("text"):
                yield block["file"], int(x["offset"], 16), x["original"], x["text"]


def lint_doc(doc: dict, name: str = "") -> Tuple[Stats, List[Tuple[int, str, str, str]]]:
    """(stats, [(offset, kind, message, english)]) for a translation document."""
    st = Stats(name)
    warnings = []
    for file, off, jp, en in lines_of(doc):
        st.strings += 1
        st.free += timing.fixed_lines(file, off, jp) is None
        for kind, msg in lint_line(file, off, jp, en):
            st.counts[kind] += 1
            warnings.append((off, kind, msg, en))
    return st, warnings


def lint_path(path: Path):
    return lint_doc(json.loads(Path(path).read_text(encoding="utf-8")), Path(path).name)


def header(width: int = 24) -> str:
    return (f"{'file':<{width}} {'strings':>7} " + " ".join(f"{HEADERS[k]:>9}" for k in KINDS))


def row(st: Stats, width: int = 24) -> str:
    return (f"{st.name:<{width}} {st.strings:>7} "
            + " ".join(f"{st.rate(k):>8.1f}%" for k in KINDS))


def summary(st: Stats) -> str:
    """A one-paragraph summary of one file's rates (for draft.py --check)."""
    if not st.strings:
        return "style: no dialogue lines"
    parts = [f"{HEADERS[k]} {st.counts[k]} ({st.rate(k):.1f}%)" for k in KINDS]
    return (f"style (warnings only): {st.strings} strings, {st.free} with free lines; "
            + ", ".join(parts))


def main(argv=None):
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("files", nargs="*", type=Path)
    ap.add_argument("--all", action="store_true",
                    help="every translation/*.json, one summary row per file")
    ap.add_argument("--summary", action="store_true", help="no per-string warnings")
    ap.add_argument("--kind", action="append", choices=KINDS,
                    help="print only these warnings (repeatable)")
    a = ap.parse_args(argv)
    files = list(a.files)
    if a.all:
        files += sorted((ROOT / "translation").glob("*.json"))
    if not files:
        ap.error("give translation files or --all")
    total = Stats("TOTAL")
    rows = []
    for p in files:
        st, warnings = lint_path(p)
        if not st.strings:
            continue
        total.add(st)
        rows.append(st)
        if a.all or a.summary:
            continue
        print(f"{p}:")
        for off, kind, msg, en in warnings:
            if a.kind and kind not in a.kind:
                continue
            print(f"  {off:#07x} {kind}: {msg}  {en!r}")
        print("  " + summary(st))
    if a.all or a.summary or len(rows) > 1:
        width = max([len(s.name) for s in rows] + [5])
        print(header(width))
        for st in rows:
            print(row(st, width))
        if len(rows) > 1:
            print(row(total, width))
    return 0


if __name__ == "__main__":
    sys.exit(main())
