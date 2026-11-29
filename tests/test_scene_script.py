"""The pieces of tools/scene_script.py that don't need extracted/."""

import struct
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "tools"))

import scene_script as ss  # noqa: E402
import script_survey  # noqa: E402
from tokipatch import script  # noqa: E402


class SpeakerTest(unittest.TestCase):
    def test_codes(self):
        self.assertEqual(ss.speaker(0x00), "player 『")
        self.assertEqual(ss.speaker(0x01, "Yuko"), "Yuko 「")
        self.assertEqual(ss.speaker(0x02, "Yuko"), "Yuko, reply to the choice")
        self.assertIn("thought", ss.speaker(0x06))
        self.assertEqual(ss.speaker(0x13), "code 13")
        self.assertEqual(ss.speaker(None), "speaker unknown")

    def test_label_in_string(self):
        who = ss.speaker(0x07, "Mio", "{>Capt}Hey, you.")
        self.assertTrue(who.startswith("Capt 「"), who)
        self.assertIn("narration", who)       # the code is kept for reference
        self.assertTrue(ss.speaker(0x07, None, "{<Tchr}Hm.").startswith("Tchr （）"))

    def test_prologue_table(self):
        self.assertEqual(ss.speaker(0x0D, None, "", ss.PROLOGUE), "Yoshio 「")
        self.assertEqual(ss.speaker(0x3F, None, "", ss.PROLOGUE), "speaker byte 0x3f")

    def test_file_girl(self):
        self.assertEqual(ss.file_girl("CDROM/SERIFU/DATE_FU.BIN"), "Shiori")
        self.assertEqual(ss.file_girl("CDROM/SERIFU/EVENT_AS.BIN"), "Yuko")
        self.assertEqual(ss.file_girl("CDROM/BUNKA/KS_S61.BIN"), "Mio")
        self.assertEqual(ss.file_girl("CDROM/BUNKA/KT_S6W.BIN"), "Ayako")
        self.assertIsNone(ss.file_girl("CDROM/SERIFU/GEKO.BIN"))
        self.assertEqual(ss.short("/cdrom/serifu/geko.bin"), "SERIFU/GEKO.BIN")


class BudgetTest(unittest.TestCase):
    def test_slots_merge_into_gaps_and_tables_split_them(self):
        base = 0x80198000
        a = script.encode_original("あ") + b"\0"          # 3 bytes, padded to 4
        b = script.encode_original("いう") + b"\0"        # 5 bytes, padded to 8
        c = script.encode_original("え") + b"\0\0"
        data = a + b"\0" + b + b"\0" * 3 + struct.pack("<I", base) + c
        strings = {0: "あ", 4: "いう", 16: "え"}
        got = ss.slots_and_gaps(data, strings)
        self.assertEqual(got[0], (4, 12))
        self.assertEqual(got[4], (8, 12))
        self.assertEqual(got[16], (4, 4))        # the pointer word splits the gap


class SectionTest(unittest.TestCase):
    def file_with_section(self):
        """A tiny script file: two strings in one part, EVENT_FU layout."""
        base = 0x80198000
        s1 = script.encode_original("あ") + b"\0"
        s2 = script.encode_original("い") + b"\0"
        data = bytearray(0x40)
        data[0:4], data[4:8] = s1 + b"\0", s2 + b"\0"
        struct.pack_into("<2I", data, 0x10, base + 0, base + 4)     # string list
        data[0x18:0x1B] = bytes([0x01, 0x00, 0xFF])                 # code bytes
        struct.pack_into("<I", data, 0x20, base + 0x10)             # master
        struct.pack_into("<I", data, 0x24, base + 0x18)             # code lists
        return bytes(data), base

    def test_walk(self):
        data, base = self.file_with_section()
        parts = script_survey.walk(data, base, base + 0x20, base + 0x24, with_codes=True, strict=False)
        self.assertEqual(parts, [[(0, 1), (4, 0)]])

    def test_drop_subsumed(self):
        whole = {"index": None, "parts": [[(0, 1)], [(4, 0), (8, 1)]]}
        tail = {"index": None, "parts": [[(4, 0), (8, 1)]]}
        twin = {"index": 3, "parts": [[(0x20, 1)]]}
        twin2 = {"index": 3, "parts": [[(0x20, 1)]]}
        out = ss.drop_subsumed([whole, tail, twin, twin2])
        self.assertEqual(out, [whole, twin])
        self.assertEqual(whole["index"], 4)      # code-built: after the entries


class RenderTest(unittest.TestCase):
    def test_text(self):
        def e(off, code, who, jp, en, **kw):
            d = {"offset": off, "code": code, "speaker": who, "fixed": None, "japanese": jp,
                 "english": en, "source": "x.json", "kind": "dialogue", "pause": False,
                 "empty": False, "listed": True, "slot": 8, "gap": 16, "bytes": 6,
                 "flag": "", "error": None}
            d.update(kw)
            return d
        doc = {"file": "CDROM/SERIFU/X.BIN", "base": "0x80198000", "proportional": True,
               "largest_gap": 16, "section_count": 1, "strings": 3, "pauses": 1,
               "to_translate": 2, "translated": 2, "unplaced": 1,
               "sections": [{"index": 0, "title": "test", "girl": "Yuko", "origin": "here",
                             "shared": [], "parts": [[
                                 e(0, 3, "player, choice", "あ{q}い", "A{q}B", fixed="a choice"),
                                 e(8, 2, "Yuko, reply", "う\nえ", "C\nD", flag="over-slot")]]},
                            {"index": "unplaced", "title": "rest", "girl": None, "origin": "scan",
                             "shared": [], "parts": [[e(0x20, None, "speaker unknown", "…", None,
                                                       pause=True)]]}]}
        text = ss.render_text(doc)
        self.assertIn("== section 0: test", text)
        self.assertIn("    JP | 1) あ\n       | 2) い\n", text)
        self.assertIn("    EN | 1) A\n       | 2) B\n", text)
        self.assertIn("        fixed: a choice", text)
        self.assertIn("    EN | C\n       | D\n", text)
        self.assertIn("en 6 over-slot", text)
        self.assertIn("[pause (stays Japanese)]", text)
        self.assertIn("    EN | (none)", text)
        self.assertNotIn("-- part", text.split("== section unplaced")[1])


if __name__ == "__main__":
    unittest.main()
