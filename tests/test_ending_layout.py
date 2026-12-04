"""The ending's layout limits with free line counts (game-internals §6ac).

The epilogue column fits the glyph cache and the text entries.

ENDING.EXN lays every string of an epilogue out at once and then scrolls the
column, so all of its glyphs are in the cache together. The cache has 384
slots (three 128-slot VRAM columns, §6a); from slot 384 on the third
column's places are reused, so earlier letters would be overwritten. Line
counts are free in EPILOG.BIN (timing.py), so this checks the column as a
whole: the shared strings at their longest, plus each girl's two longest
strings and the closing line (Ijuin's one long string replaces the
closing). The count is a little high (the trace of a run showed fewer
slots than glyph_count gives), which keeps it on the safe side.

The player's lines at the tree are drawn from y 72 down, 16 px a line, with
no box to scroll them: a 5th line would be below the screen (y 136). The
player's strings (speaker code 0, also the classroom's) stay within 4 lines.
"""

import json
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "tools"))

from tokipatch import font, script  # noqa: E402

SLOTS = 384
ENTRIES = 52
INTRO, ANYWAY, FAILED, CLOSING, IJUIN = 0x2D4C, 0x2F1C, 0x3364, 0x3504, 0xCA4
LOOKING_BACK = (0x2D7C, 0x2DB0, 0x2DE4, 0x2E18, 0x2E48, 0x2E80, 0x2EB0, 0x2EEC)
CAREERS = range(0x2F50, CLOSING)          # the career lines, FAILED excluded below
# Each girl's epilogue strings (file offsets): a "so-and-so is going to..."
# line and her closing thought; the bad ending's (nobody) one string.
GIRLS = {"Yuko": (0x0, 0x2A0), "Shiori": (0x3E0, 0x700), "Yuina": (0x800, 0xBB0),
         "Ayako": (0xFAC, 0x12F0), "Mira": (0x13BC, 0x1640), "Mio": (0x1720, 0x1A80),
         "Yukari": (0x1B5C, 0x1ED0), "Nozomi": (0x1FA8, 0x2240), "Megumi": (0x2330, 0x2670),
         "Saki": (0x275C, 0x2AB0), "nobody": (0x2B8C, 0x2D00), "Yumi": (0x39E8, 0x3CB0),
         "Miharu": (0x3DBC, 0x4000)}


def block(name: str) -> dict:
    return json.loads((ROOT / "translation" / name).read_text(encoding="utf-8"))["dialogue"][0]


def wrapped(item: dict, text: str, pairs) -> str:
    cells = item.get("max_cells", script.MAX_CELLS)
    return script.wrap(text, pairs, cells, cells - 2, True)


def measure() -> dict:
    """Offset -> (glyph slots, display lines) of each epilogue string."""
    pairs = font.PairEncoder()
    item = block("epilogue.json")
    out = {}
    for line in item["lines"]:
        widths = script.encode_english(wrapped(item, line["text"], pairs), pairs)[1]
        out[int(line["offset"], 16)] = (script.glyph_count(widths), len(widths))
    return out


def columns(k: int):
    """(who, worst-case total of measure()[...][k]) for every epilogue."""
    m = {o: v[k] for o, v in measure().items()}
    shared = (m[INTRO] + max(m[o] for o in LOOKING_BACK) + m[ANYWAY] + m[FAILED]
              + max(m[o] for o in m if o in CAREERS and o != FAILED))
    for girl, (start, end) in GIRLS.items():
        own = sorted((m[o] for o in m if start <= o < end), reverse=True)
        yield girl, shared + sum(own[:2]) + m[CLOSING]
    yield "Ijuin", shared + m[IJUIN]


class EpilogueColumnTest(unittest.TestCase):
    def test_every_epilogue_fits_the_glyph_cache(self):
        for who, total in columns(0):
            self.assertLessEqual(total, SLOTS, f"{who}'s epilogue: {total} glyph slots")

    def test_every_epilogue_fits_the_text_entries(self):
        # One add_text entry a display line, 52 on a screen (§6e "Overall ceilings").
        for who, total in columns(1):
            self.assertLessEqual(total, ENTRIES, f"{who}'s epilogue: {total} lines")


class PlayerLinesTest(unittest.TestCase):
    def test_player_lines_fit_below_the_tree(self):
        item = block("ending.json")
        try:
            import script_survey
            codes = script_survey.survey(item["file"], int(item["base"], 0))["codes"]
        except (ImportError, OSError, KeyError) as e:
            self.skipTest(f"needs the extracted disc files: {e}")
        pairs = font.PairEncoder()
        for line in item["lines"]:
            if codes.get(int(line["offset"], 16)) == 0:
                n = wrapped(item, line["text"], pairs).count("\n") + 1
                self.assertLessEqual(n, 4, f"{line['offset']}: {n} lines")


if __name__ == "__main__":
    unittest.main()
