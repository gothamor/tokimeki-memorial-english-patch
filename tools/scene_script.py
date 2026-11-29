"""Write a script file as it plays: sections, parts, speakers, Japanese, English, budget.

Usage:
  python tools/scene_script.py CDROM/SERIFU/DATE_FU.BIN [--section N] [--json] [-o OUT] [--base 0x...]
  python tools/scene_script.py translation/shiori_dates.json [--section N] [--json]

For the rewrite of the translation: translators see each line in its scene,
not one at a time as in tools/draft.py's todo list. For every string of the
file (the same set draft.py lists: dump_dialogue.py's scan plus the strings
the section tables reach) it prints, grouped by section and part in the
order the tables list them:

- the offset and the code byte from the section's FF-terminated code list
  (game-internals 6j "Per-string codes", 6k "Code bytes", 6n), as a speaker:
  player 『, the section's girl 「, her reply, a choice, a thought, a note,
  narration, a sound; an in-string label ({>Capt}, {-???}, 6p) names the
  speaker instead;
- whether its display lines are fixed (tokipatch/timing.fixed_lines, with
  the reason) or free, and whether the file is drawn proportionally;
- the Japanese and the current English (from the translation JSON given,
  else from translation/*.json);
- its own slot (its bytes, NUL and padding: what the English may use
  without borrowing) and the free gap the slot is part of (neighbouring
  strings' slots merge; pointer lists split them), as dialogue_budget.py
  --all counts them, and the English's bytes as the patcher encodes them.
  "over-slot": longer than its own slot; "OVER-GAP": longer than its gap.

Pure-punctuation pauses stay Japanese (draft.py) and are marked "pause".
Strings no section reaches come last, under "unplaced", so nothing is
missed. Where the sections come from:

- SERIFU/DATE_*.BIN: DATE.EXN's 27 sections for the file's girl, as the
  fill function writes them (tools/date_sections.py, 6k), named by place;
- the files tools/geko_sections.py knows (GEKO, G_INVITE, G_APPEAR, NYUBU,
  XMAS, WHITE, VALEN, SHOGATU, GASSHUKU, GASSH_FU, SHUGAKU): their tables,
  one section per girl (6n-6y);
- EXEDIR/NAME_ENT.EXN: the prologue's 43-string list at 0x1B958 and its
  speaker/voice byte per line at 0x1BA04 (6e); the rest of the overlay
  (album prompts, name entry) is unplaced;
- anything else: tools/script_survey.py's tables (static tables first,
  then code-built ones), one section per table entry (BUNKA/*.BIN: one or
  two code-built sections with up to ~170 parts each; EVENT_*.BIN: the
  shared 79-entry event table, 6j/6z).

The output is a copy of the game script: it goes to extracted/rewrite/
(AGENTS.md rule 9) and must never be committed.
"""

from __future__ import annotations

import argparse
import json
import re
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "tools"))
from tokipatch import font, patcher, script, timing  # noqa: E402

EX = ROOT / "extracted"
PUNCT = re.compile(r"^[‥…。・？！\s　\n]*$")      # draft.py's pause lines
EXN_BASE = 0x80132000

# Girl of a file, from its two-letter code (DATE_xx, EVENT_xx, BUNKA/xx_*).
GIRLS = {"FU": "Shiori", "KI": "Mio", "KS": "Mio", "HI": "Yuina", "KA": "Ayako",
         "KT": "Ayako", "NI": "Saki", "KO": "Yukari", "KY": "Nozomi", "KG": "Mira",
         "AS": "Yuko", "MI": "Megumi", "SA": "Yumi"}

# Code bytes (game-internals 6j, 6k, 6n, 6p, 6v). {girl} is the section's girl.
CODES = {0x00: "player 『", 0x01: "{girl} 「", 0x02: "{girl}, reply to the choice",
         0x03: "player, choice", 0x04: "note/narration", 0x06: "player, thought （）",
         0x07: "narration/sound", 0x08: "player, action choice", 0x09: "sound/placeholder",
         0x0A: "Yoshio", 0x0B: "Shiori (second girl)", 0x0C: "{girl}, box start (0C+0D)",
         0x0D: "{girl}, box end (0C+0D)", 0x0E: "prompt", 0x10: "sound (ring)"}

# NAME_ENT.EXN's prologue (game-internals 6e): one speaker/voice byte per
# line. The low nibble is the voice (F: none); the speakers below were read
# off the lines themselves (0x1F lines end in the thought's ")").
PROLOGUE_TABLE, PROLOGUE_SPEAKERS, PROLOGUE_COUNT = 0x1B958, 0x1BA04, 43
PROLOGUE = {0x0F: "player 『", 0x1F: "player, thought （）", 0x0D: "Yoshio 「",
            0x0C: "Ijuin 「", 0x00: "Shiori 「", 0x1E: "classmate girl 1 「",
            0x2E: "classmate girl 2 「"}

LABEL_KIND = {">": "「", "<": "（）", "-": "「", "+": "「"}


def short(disc: str) -> str:
    disc = disc.upper().lstrip("/")
    return disc[len("CDROM/"):] if disc.startswith("CDROM/") else disc


def file_girl(disc: str):
    name = Path(disc).stem.upper()
    m = re.match(r"(?:DATE|EVENT)_(\w\w)$", name) or re.match(r"(\w\w)_S6", name)
    if m and ("BUNKA/" in disc.upper() or "SERIFU/" in disc.upper()):
        return GIRLS.get(m.group(1))
    return None


def speaker(code, girl=None, text: str = "", table=None) -> str:
    """Who says a string, from its code byte and an in-string label."""
    if code is None:
        who = "speaker unknown"
    elif table is not None:
        who = table.get(code, f"speaker byte {code:#04x}")
    else:
        who = CODES.get(code, f"code {code:02X}").replace("{girl}", girl or "girl")
    m = re.match(r"\{([><+-])([^{}\n]*)\}", text)
    if m:
        who = f"{m.group(2).strip()} {LABEL_KIND[m.group(1)]} (in-string label; code: {who})"
    return who


def slots_and_gaps(data: bytes, strings: dict):
    """{offset: (slot, gap)} as dialogue_budget.py --all counts them."""
    slots = {}
    for off, jp in strings.items():
        cap = len(script.encode_original(jp)) + 1
        while off + cap < len(data) and (off + cap) % 4 and data[off + cap] == 0:
            cap += 1
        slots[off] = cap
    out, gap = {}, []
    for off in sorted(slots):
        if gap and gap[-1][1] == off:
            gap[-1][1] = off + slots[off]
            gap[-1][2].append(off)
        else:
            gap.append([off, off + slots[off], [off]])
    for a, b, members in gap:
        for off in members:
            out[off] = (slots[off], b - a)
    return out


# --- sections -----------------------------------------------------------

def _walk(x, base, master, codes):
    import script_survey
    return script_survey.walk(x, base, master, codes, with_codes=True, strict=False)


def date_sections_of(disc, x, base):
    import date_sections as ds
    g = re.search(r"DATE_(\w\w)\.BIN$", disc.upper())
    if not g or g.group(1) not in ds.GIRL_FILES:
        return None
    exn = (EX / "CDROM/EXEDIR/DATE.EXN").read_bytes()
    table = ds.girl_table(exn, ds.GIRL_FILES.index(g.group(1)))
    names = {}
    try:
        place = ["Neighborhood park"] + ds.place_names()
        for info in ds.scan_places(exn).values():
            names[info.get("slot")] = f"place {info['place']} {place[info['place']]}"
    except Exception:  # noqa: BLE001
        pass
    girl = GIRLS[g.group(1)]
    out = []
    for s in range(ds.SECTIONS):
        title = names.get(s) or ds.SHARED.get(s, "?")
        parts = _walk(x, base, table[s], table[ds.SECTIONS + s])
        out.append({"index": s, "title": title, "girl": girl,
                    "origin": f"EXEDIR/DATE.EXN section table {ds.TABLE:#x}, entry {s}",
                    "parts": parts})
    return out


def geko_family():
    import geko_sections as gs
    return {
        "SERIFU/GEKO.BIN": ("GEKO.EXN", gs.TABLE, 12, gs.GIRLS, gs.BASE, "6n"),
        "SERIFU/G_INVITE.BIN": ("GEKO.EXN", gs.INVITE_TABLE, 13, gs.INVITE_NAMES, gs.BASE, "6o"),
        "SERIFU/G_APPEAR.BIN": ("SHOUGATU.EXN", gs.APPEAR_TABLE, 9, gs.APPEAR_NAMES, gs.BASE, "6p"),
        "SERIFU/NYUBU.BIN": ("KANGEI.EXN", gs.NYUBU_TABLE, 8, gs.NYUBU_NAMES, gs.BASE, "6q"),
        "SERIFU/XMAS.BIN": ("SHOUGATU.EXN", gs.XMAS_TABLE, 13, gs.XMAS_NAMES, gs.BASE, "6t"),
        "SERIFU/WHITE.BIN": ("SHOUGATU.EXN", gs.WHITE_TABLE, 13, gs.WHITE_NAMES, gs.BASE, "6u"),
        "SERIFU/VALEN.BIN": ("VALEN.EXN", gs.VALEN_TABLE, 13, gs.VALEN_NAMES, gs.BASE, "6v"),
        "SERIFU/SHOGATU.BIN": ("SHOUGATU.EXN", gs.NEWYEAR_TABLE, 15, gs.NEWYEAR_NAMES, gs.BASE, "6w"),
        "SERIFU/GASSHUKU.BIN": ("KANGEI.EXN", gs.CAMP_TABLE, 8, gs.CAMP_NAMES, gs.BASE, "6x"),
        "SERIFU/GASSH_FU.BIN": ("KANGEI.EXN", gs.CAMP_FU_TABLE, 1, ["Shiori"], 0x801B4400, "6x"),
        "SERIFU/SHUGAKU.BIN": ("SHUGAKU.EXN", gs.TRIP_TABLE, 13, gs.TRIP_NAMES, gs.BASE, "6y"),
    }


def geko_sections_of(disc, x, base):
    import geko_sections as gs
    fam = geko_family().get(short(disc))
    if not fam:
        return None
    exn_name, table, count, names, fbase, ref = fam
    exn = (EX / "CDROM/EXEDIR" / exn_name).read_bytes()
    out = []
    for g, _master, parts in gs.sections(x, exn, table, count, fbase):
        name = names[g]
        girl = None if name.startswith("(") or name[:1].islower() else name
        out.append({"index": g, "title": name, "girl": girl,
                    "origin": f"EXEDIR/{exn_name} section table {table:#x}, entry {g} (game-internals {ref})",
                    "parts": [s for _, s in parts]})
    return out


def prologue_sections_of(disc, x, base):
    if short(disc) != "EXEDIR/NAME_ENT.EXN":
        return None
    ptrs = struct.unpack_from(f"<{PROLOGUE_COUNT}I", x, PROLOGUE_TABLE)
    part = [(p - base, x[PROLOGUE_SPEAKERS + i]) for i, p in enumerate(ptrs)]
    return [{"index": 0, "title": "prologue (entrance ceremony, after name entry)", "girl": None,
             "origin": f"NAME_ENT.EXN string list {PROLOGUE_TABLE:#x}, speaker/voice bytes "
                       f"{PROLOGUE_SPEAKERS:#x} (game-internals 6e)",
             "speakers": PROLOGUE, "parts": [part]}]


def survey_sections_of(disc, x, base):
    """One section per entry of script_survey.py's tables (static first, by
    entry index; code-built ones numbered after them)."""
    import script_survey as ss
    r = ss.survey(disc, base)
    listed = set(file_strings(x, base, r["reached"]))
    bins = {n: (b, d) for n, b, d in ss.binaries()}
    bins["(self)"] = (base, x)
    girl = file_girl(disc)
    cands = []
    for t in sorted(r["tables"], key=lambda t: (t["kind"] != "static", -t["covers"])):
        if t["kind"] not in ("static", "code"):
            continue
        sbase, data = bins[t["in"]]
        if t["kind"] == "static":
            n = t["count"]
            words = struct.unpack_from(f"<{2 * n}I", data, t["at"] - sbase)
            pairs = list(zip(words[:n], words[n:]))
            labels = [f"{t['in']} table {t['at']:#x}, entry {k}" for k in range(n)]
        else:
            consts = code_constants(data, base, len(x))
            pairs, labels = [], []
            for i, (o, m) in enumerate(consts):
                for _, c in consts[i + 1:i + 8]:
                    parts = _walk(x, base, m, c)
                    if parts and all(b <= 0x1F for st in parts for _, b in st):
                        pairs.append((m, c))
                        labels.append(f"{t['in']} code at {sbase + o:#x} (masters {m:#x}, codes {c:#x})")
                        break
        for (m, c), label in zip(pairs, labels):
            parts = _walk(x, base, m, c)
            if not parts or not all(b <= 0x1F for st in parts for _, b in st):
                continue
            # Only strings in draft.py's list: guessed pairs can read the
            # file against another file's table (game-internals 6z).
            parts = [[(o, b) for o, b in st if o in listed] for st in parts]
            parts = [st for st in parts if st]
            if parts:
                k = int(label.rsplit(" ", 1)[1]) if t["kind"] == "static" else None
                cands.append({"index": k, "title": f"entry {k}" if k is not None else "code-built",
                              "girl": girl, "origin": label, "parts": parts})
    return drop_subsumed(cands)


def drop_subsumed(cands):
    """Drop a candidate section whose strings another one also reaches (a
    sub-range of its master list: BUNKA's code holds a second pointer into
    the same list; the shared event table is in four overlays), then number
    the code-built ones (index None) after the table entries."""
    reach = [{o for st in c["parts"] for o, _ in st} for c in cands]
    out = [c for i, c in enumerate(cands)
           if not any(j != i and (reach[i] < reach[j] or (reach[i] == reach[j] and j < i))
                      for j in range(len(cands)))]
    nxt = max([c["index"] for c in out if c["index"] is not None], default=-1) + 1
    for c in out:
        if c["index"] is None:
            c["index"], nxt = nxt, nxt + 1
    return out


def code_constants(data: bytes, base: int, size: int):
    """[(offset, value)]: lui + ori/addiu constants into [base, base+size)
    (script_survey.py's code-built tables)."""
    out, hireg = [], {}
    for o in range(0, len(data) - 3, 4):
        w = struct.unpack_from("<I", data, o)[0]
        op, rs, rt, imm = w >> 26, (w >> 21) & 31, (w >> 16) & 31, w & 0xFFFF
        if op == 0x0F:
            hireg[rt] = (imm << 16, o)
        elif op in (0x09, 0x0D) and rs in hireg and o - hireg[rs][1] < 64:
            v = hireg[rs][0] + (imm - 0x10000 if op == 0x09 and imm & 0x8000 else imm)
            v &= 0xFFFFFFFF
            if base <= v < base + size:
                out.append((o, v))
    return out


def find_sections(disc, x, base):
    for f in (date_sections_of, geko_sections_of, prologue_sections_of):
        s = f(disc, x, base)
        if s is not None:
            return s
    return survey_sections_of(disc, x, base)


# --- the file's strings and English -------------------------------------

def file_strings(x: bytes, base: int, reached):
    """draft.py's list: dump_dialogue.py's scan plus decodable reached strings."""
    import dump_dialogue
    lines = dict(dump_dialogue.targets(x, base))
    for o in sorted(set(reached) - set(lines)):
        try:
            t = script.decode(script.read_string(x, o))
        except Exception:  # noqa: BLE001
            continue
        if t and any(ord(ch) > 0x7F for ch in t):
            lines[o] = t
    return lines


def english_for(disc: str, first: Path = None):
    """{offset: (english, source, kind)} from `first`, then translation/*.json."""
    out = {}
    paths = ([first] if first else []) + sorted((ROOT / "translation").glob("*.json"))
    for p in paths:
        try:
            doc = json.loads(Path(p).read_text(encoding="utf-8"))
        except (OSError, ValueError):
            continue
        for b in doc.get("dialogue", []):
            if short(b.get("file", "")) != short(disc):
                continue
            for line in b.get("lines", []):
                if line.get("text"):
                    out.setdefault(int(line["offset"], 16), (line["text"], Path(p).name, "dialogue"))
        for s in doc.get("strings", []):
            if short(s.get("file", "")) == short(disc) and s.get("text") is not None:
                out.setdefault(int(s["offset"], 16), (s["text"], Path(p).name, "in place"))
    return out


def files_of_json(path: Path):
    doc = json.loads(path.read_text(encoding="utf-8"))
    seen = []
    for b in doc.get("dialogue", []):
        if b["file"] not in [f for f, _ in seen]:
            seen.append((b["file"], int(b["base"], 0)))
    return seen


def default_base(disc: str, x: bytes):
    if short(disc).startswith("EXEDIR/"):
        return EXN_BASE
    fam = geko_family().get(short(disc))
    if fam:
        return fam[4]
    import dump_dialogue
    return dump_dialogue.guess_base(x)


# --- building the scene script --------------------------------------------

def build(disc: str, base: int = None, translation: Path = None):
    disc = disc.upper().lstrip("/")
    if not disc.startswith("CDROM/") and disc != "SLPM_86.053":
        disc = "CDROM/" + disc
    x = (EX / disc).read_bytes()
    base = default_base(disc, x) if base is None else base
    sections = find_sections(disc, x, base)
    reached = {o for s in sections for part in s["parts"] for o, _ in part}
    strings = file_strings(x, base, reached)
    english = english_for(disc, translation)
    # Gaps as dialogue_budget.py --all: every string that may be repacked.
    # Pauses stay, and `strings` entries are patched in place (own slot only).
    # (A pause some translation has English for is repacked like the rest.)
    kind_of = lambda o: english.get(o, (0, 0, None))[2]
    budget = slots_and_gaps(x, {o: t for o, t in strings.items()
                                if (not PUNCT.match(t) or kind_of(o) == "dialogue")
                                and kind_of(o) != "in place"})
    largest = max((g for _, g in budget.values()), default=0)
    pairs = font.PairEncoder()
    prop = timing.proportional(disc)

    def entry(off, code, girl, table=None):
        jp = strings.get(off)
        if jp is None:
            try:
                jp = script.decode(script.read_string(x, off))
            except Exception:  # noqa: BLE001
                jp = ""
        en, src, kind = english.get(off, (None, None, None))
        e = {"offset": off, "code": code, "speaker": speaker(code, girl, jp, table),
             "fixed": timing.fixed_lines(disc, off, jp), "japanese": jp, "english": en,
             "source": src, "kind": kind, "pause": bool(jp) and bool(PUNCT.match(jp)),
             "empty": not jp,
             "listed": off in strings}
        slot, gap = budget.get(off, (None, None))
        if kind == "in place":
            slot, gap = len(script.encode_original(jp)) + 1, None
            while off + slot < len(x) and (off + slot) % 4 and x[off + slot] == 0:
                slot += 1
        if slot is None and (not e["pause"] or en is not None) and jp:
            slot = len(script.encode_original(jp)) + 1     # not a draft.py string
        e["slot"], e["gap"] = slot, gap
        e["bytes"], e["flag"], e["error"] = None, "", None
        if en is not None:
            try:
                if kind == "dialogue":
                    e["bytes"] = len(patcher.prepare_dialogue(disc, off, jp, en, pairs)[0]) + 1
                else:
                    e["bytes"] = len(script.encode_english(en, pairs)[0]) + 1
            except ValueError as ex:
                e["error"] = str(ex)
                try:
                    e["bytes"] = len(script.encode_english(en, pairs)[0]) + 1
                except Exception:  # noqa: BLE001
                    pass
            if e["bytes"] and e["bytes"] > largest:
                e["flag"] = "OVER-GAP"
            elif e["bytes"] and slot and e["bytes"] > slot:
                e["flag"] = "over-slot"
        return e

    placed, out_sections = {}, []
    for s in sections:
        idx = s["index"]
        parts, also = [], []
        for part in s["parts"]:
            items = []
            for off, code in part:
                if off in placed:
                    also.append((off, placed[off]))
                    continue
                placed[off] = idx
                items.append(entry(off, code, s.get("girl"), s.get("speakers")))
            if items:
                parts.append(items)
        if parts:
            out_sections.append({"index": idx, "title": s["title"], "girl": s.get("girl"),
                                 "origin": s["origin"], "parts": parts,
                                 "shared": sorted({o for o, _ in also})})
    rest = [entry(o, None, None) for o in sorted(strings) if o not in placed]
    if rest:
        out_sections.append({"index": "unplaced", "title": "strings no section reaches (file order)",
                             "girl": None, "origin": "dump_dialogue.py's pointer scan",
                             "parts": [rest], "shared": []})
    every = [e for s in out_sections for p in s["parts"] for e in p]
    listed = [e for e in every if e["listed"]]
    return {"file": disc, "base": f"{base:#x}", "proportional": prop, "largest_gap": largest,
            "section_count": sum(s["index"] != "unplaced" for s in out_sections),
            "strings": len(listed), "pauses": sum(e["pause"] for e in listed),
            "to_translate": sum(not e["pause"] for e in listed),
            "translated": sum(bool(e["english"]) for e in listed if not e["pause"]),
            "unplaced": len(rest), "sections": out_sections}


def render_text(doc, only=None) -> str:
    w = []
    w.append(f"# {doc['file']}  base {doc['base']}  "
             f"{'proportional' if doc['proportional'] else 'monospaced pairs'}")
    w.append(f"# {doc['strings']} strings: {doc['to_translate']} to translate "
             f"({doc['translated']} have English), {doc['pauses']} pauses stay Japanese; "
             f"{doc['section_count']} sections, "
             f"{doc['unplaced']} unplaced")
    w.append("# Game script: keep in extracted/, never commit (AGENTS.md rule 9).")
    w.append("# slot = own bytes incl. NUL+padding; gap = free run it belongs to; en = English bytes;")
    w.append(f"# over-slot: en > slot; OVER-GAP: en > the file's largest gap ({doc['largest_gap']})")
    for s in doc["sections"]:
        if only is not None and str(s["index"]) != str(only):
            continue
        n = sum(len(p) for p in s["parts"])
        w.append("")
        w.append(f"== section {s['index']}: {s['title']}  ({len(s['parts'])} parts, {n} strings)")
        w.append(f"   from {s['origin']}" + (f"; girl {s['girl']}" if s["girl"] else ""))
        if s["shared"]:
            w.append("   also reaches (listed in an earlier section): "
                     + " ".join(f"{o:#x}" for o in s["shared"]))
        for k, part in enumerate(s["parts"]):
            if s["index"] != "unplaced":
                w.append(f"-- part {k}")
            for e in part:
                code = f"c{e['code']:02X}" if e["code"] is not None else "c--"
                lines = ("empty placeholder" if e["empty"] else
                         "pause (translated anyway)" if e["pause"] and e["english"] else
                         "pause (stays Japanese)" if e["pause"]
                         else "lines fixed" if e["fixed"] else "lines free")
                bud = (f"slot {e['slot'] or '-'} gap {e['gap'] or '-'} en {e['bytes'] or '-'}"
                       + (f" {e['flag']}" if e["flag"] else ""))
                w.append(f"{e['offset']:#07x} {code} {e['speaker']}  [{lines}]  {bud}"
                         + ("" if e["listed"] else "  (not in draft.py's list)"))
                if e["fixed"]:
                    w.append(f"        fixed: {e['fixed']}")
                for tag, text in (("JP", e["japanese"]), ("EN", e["english"])):
                    if text is None:
                        w.append(f"    {tag} | (none)")
                        continue
                    # Options ({q}) one per line, numbered as the choice box shows them.
                    opts, first = text.split("{q}"), True
                    for k, opt in enumerate(opts):
                        for i, ln in enumerate(opt.split("\n")):
                            num = (f"{k + 1}) " if i == 0 else "   ") if len(opts) > 1 else ""
                            w.append(f"    {tag if first else '  '} | {num}{ln}")
                            first = False
                if e["kind"] == "in place":
                    w.append(f"       ({e['source']}, in place)")
                if e["error"]:
                    w.append(f"    !! {e['error']}")
    return "\n".join(w) + "\n"


def main():
    sys.stdout.reconfigure(encoding="utf-8")
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("file", help="disc path (CDROM/SERIFU/DATE_FU.BIN) or translation/*.json")
    ap.add_argument("--section", help="only this section (its index, or 'unplaced')")
    ap.add_argument("--json", action="store_true", help="write JSON instead of text")
    ap.add_argument("--base", type=lambda s: int(s, 0))
    ap.add_argument("-o", "--output", help="output file ('-' for stdout); default extracted/rewrite/")
    a = ap.parse_args()
    src = Path(a.file)
    if src.suffix.lower() == ".json" and src.exists():
        jobs = [(f, a.base if a.base is not None else b, src) for f, b in files_of_json(src)]
        if not jobs:
            sys.exit(f"{src}: no dialogue block")
    else:
        jobs = [(a.file, a.base, None)]
    for disc, base, tr in jobs:
        doc = build(disc, base, tr)
        if a.section is not None:
            doc["sections"] = [s for s in doc["sections"] if str(s["index"]) == a.section]
        body = (json.dumps(doc, ensure_ascii=False, indent=1) + "\n") if a.json else render_text(doc)
        if a.output == "-":
            sys.stdout.write(body)
            continue
        out = Path(a.output) if a.output and len(jobs) == 1 else \
            EX / "rewrite" / (Path(doc["file"]).name + (".json" if a.json else ".txt"))
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(body, encoding="utf-8", newline="\n")
        print(f"{doc['file']}: {doc['strings']} strings ({doc['to_translate']} to translate, "
              f"{doc['pauses']} pauses), {doc['section_count']} "
              f"sections, {doc['unplaced']} unplaced -> {out}")


if __name__ == "__main__":
    main()
