"""Reordering assembled sentences and format strings (tokipatch/grammar.py)."""

import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

from tokipatch import font, grammar, mips, patcher, segment  # noqa: E402
from tokipatch.iso9660 import Entry  # noqa: E402

BASE = 0x80040800
STRING = BASE + 0x800


def enc(t):
    return t.encode("ascii")


class EncodeTest(unittest.TestCase):
    def test_tokens(self):
        self.assertEqual(grammar.encode("a{|}b", enc), b"a\x1fb")
        self.assertEqual(grammar.encode("{|}{=}x{$2}y{$1}", enc), b"\x1f\x1ex\x11y\x10")

    def test_misplaced_tokens(self):
        for bad in ("{=}x", "a{|}{=}x", "{|}{=}{$1}{$1}", "{|}{=}{$15}", "{$1}", "{|}{=}x{|}"):
            with self.assertRaises(ValueError, msg=bad):
                grammar.encode(bad, enc)

    def test_reorder(self):
        buf = b"4\x1f30\x1f\x1fPark\x1f\x1eHow about {Park} on " .replace(b"{Park}", b"\x13") + b"\x10/\x11?"
        self.assertEqual(grammar.reorder(buf), b"How about Park on 4/30?")
        # Never longer than what was there; no template: unchanged.
        self.assertEqual(grammar.reorder(b"plain"), b"plain")
        self.assertLessEqual(len(grammar.reorder(b"a\x1f\x1e\x10\x10\x10")), 6)

    def test_format(self):
        self.assertEqual(grammar.FORMAT.findall("%sさん"), ["%s"])
        self.assertEqual(grammar.encode_format("Hi, %s!", lambda t: b"<" + enc(t) + b">"), b"<Hi, >%s<!>")


def setup(source: str, jp: str = "テストです"):
    code = mips.assemble(source, BASE + 0x100, {"S": STRING, "STRCAT": 0x800AE100,
                                                 "STRCPY": 0x800AE0F0, "ADD_TEXT": 0x8004E788})
    data = bytearray(0x900)
    data[0x100:0x100 + len(code)] = code
    raw = jp.encode("shift_jis") + b"\0"
    data[0x800:0x800 + len(raw)] = raw
    edit = patcher.FileEdit(Entry(font.EXE, 0, len(data), False), bytes(data), data)
    bank = patcher.CodeBank(segment.Segment(), {font.EXE: edit.entry}, lambda p: edit.original,
                            lambda p, s: edit)
    return edit, bank


APPENDED = """
    lui   a1, %hi(S)
    jal   STRCAT
    addiu a1, a1, %lo(S)"""
DRAWN = """
    lui   a3, %hi(S)
    jal   ADD_TEXT
    addiu a3, a3, %lo(S)"""


class PatchTest(unittest.TestCase):
    def test_template_needs_strcat(self):
        edit, bank = setup(APPENDED)
        p = patcher.StringPatch(font.EXE, 0x800, "テストです", "{|}{=}{$1}!", "t")
        patcher.apply_string(p, edit, font.PairEncoder(), bank)
        self.assertEqual(bytes(edit.data[0x800:0x803]), b"\x1f\x1e\x10")
        edit, bank = setup(DRAWN)
        with self.assertRaisesRegex(ValueError, "strcat"):
            patcher.apply_string(p, edit, font.PairEncoder(), bank)

    def test_format_keeps_conversions(self):
        edit, bank = setup(DRAWN, "%sさん")
        ok = patcher.StringPatch(font.EXE, 0x800, "%sさん", "%s", "t")
        patcher.apply_string(ok, edit, font.PairEncoder(), bank)
        self.assertEqual(bytes(edit.data[0x800:0x803]), b"%s\0")
        edit, bank = setup(DRAWN, "%sさん")
        bad = patcher.StringPatch(font.EXE, 0x800, "%sさん", "Hey", "t")
        with self.assertRaisesRegex(ValueError, "conversions"):
            patcher.apply_string(bad, edit, font.PairEncoder(), bank)


if __name__ == "__main__":
    unittest.main()
