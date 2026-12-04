"""Free line counts, automatic wrapping and the per-string ceilings
(tokipatch/timing.py, patcher.prepare_dialogue)."""

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from tokipatch import font, patcher, script, timing  # noqa: E402

DATE = "CDROM/SERIFU/DATE_FU.BIN"
PAIRS = font.PairEncoder()


def prepare(text, original="あ\nい\nう", file=DATE, offset=0x100):
    return patcher.prepare_dialogue(file, offset, original, text, PAIRS)


class FreeLinesTest(unittest.TestCase):
    def test_fewer_and_more_lines(self):
        self.assertEqual(prepare("One line.")[2], "One line.")
        self.assertEqual(len(prepare("A\nB\nC\nD\nE\nF")[1]), 6)

    def test_name_codes_may_move_between_lines(self):
        prepare("Hi.\nI'm {P}, and you're {G}.", original="{G}さん\nあ\n{P}です")

    def test_name_codes_must_match(self):
        with self.assertRaisesRegex(ValueError, "name codes"):
            prepare("Hi.", original="{P}です")
        with self.assertRaisesRegex(ValueError, "name codes"):
            prepare("Hi, {P} and {P}.", original="{P}です")

    def test_label_must_stay(self):
        prepare("{>Capt}Hello\nthere\nall", original="{>部長}はい")
        with self.assertRaisesRegex(ValueError, "speaker label"):
            prepare("Hello", original="{>部長}はい")

    def test_paren_rule_still_holds(self):
        with self.assertRaisesRegex(ValueError, r"'\)'"):
            prepare("Hmm.", original="うーん）")
        prepare("Hmm, I wonder\nwhat to do.)", original="うーん）")


class FixedLinesTest(unittest.TestCase):
    def test_choices_keep_lines(self):
        orig = "はい{q}いいえ"
        prepare("Yes{q}No", original=orig)
        with self.assertRaisesRegex(ValueError, "same line breaks"):
            prepare("Yes\nreally{q}No", original=orig)

    def test_listed_choice_keeps_lines(self):
        self.assertTrue(timing.fixed_lines("CDROM/SERIFU/GEKO.BIN", 0x68F0, "あ\nい"))
        with self.assertRaisesRegex(ValueError, "same line breaks"):
            prepare("Walk home?", original="あ\nい", file="CDROM/SERIFU/GEKO.BIN", offset=0x68F0)

    def test_fixed_files(self):
        for f in ("CDROM/EXEDIR/NAME_ENT.EXN", "CDROM/EXEDIR/TEL.EXN", "SLPM_86.053"):
            with self.assertRaisesRegex(ValueError, "same line breaks", msg=f):
                prepare("One line.", file=f)
        # Freed after an on-screen test (testing.md "Free line counts in the ending").
        for f in ("CDROM/SERIFU/ENDING.BIN", "CDROM/SERIFU/EPILOG.BIN"):
            self.assertIsNone(timing.fixed_lines(f, 0x100, "あ\nい"), f)
        # The renderer's string copy meets its line buffer after 536 bytes.
        self.assertEqual(timing.limits("CDROM/SERIFU/EPILOG.BIN")[2], 535)
        self.assertIsNone(timing.fixed_lines(DATE, 0x100, "あ\nい"))

    def test_fixed_strings_are_not_wrapped(self):
        long = "This line is far too wide for the dialogue box"
        with self.assertRaisesRegex(ValueError, "cells wide"):
            prepare(long, original="あ", file="CDROM/EXEDIR/NAME_ENT.EXN")


class WrapTest(unittest.TestCase):
    def widths(self, text):
        return script.encode_english(text, PAIRS)[1]

    def test_fitting_text_is_unchanged(self):
        for t in ("Hey, she just looked at you!", "A\nB", "{>Capt}Hi there", ""):
            self.assertIs(script.wrap(t, PAIRS), t)

    def test_wraps_at_spaces(self):
        text = ("I can't believe it's already the end of the school year, "
                "and I still haven't told her how I feel.")
        out = script.wrap(text, PAIRS)
        self.assertEqual(out.replace("\n", " "), text)
        w = self.widths(out)
        self.assertLessEqual(w[0], script.MAX_CELLS)
        self.assertTrue(all(x <= script.MAX_CELLS - 2 for x in w[1:]), w)
        self.assertGreater(len(w), 2)
        # Script files are drawn proportionally: wrapped by px, fewer lines.
        prop = script.wrap(text, PAIRS, proportional=True)
        self.assertEqual(prepare(text)[2], prop)
        self.assertEqual(prop.replace("\n", " "), text)
        self.assertLess(prop.count("\n"), out.count("\n"))
        px = script.pixel_widths(prop, PAIRS)
        self.assertLessEqual(px[0], script.px_limit(script.MAX_CELLS))
        self.assertTrue(all(x <= script.px_limit(script.MAX_CELLS - 2) for x in px[1:]), px)

    def test_name_codes_count_at_their_longest(self):
        out = script.wrap("Good morning, {P}. Did you sleep well last night?", PAIRS)
        self.assertTrue(all(x <= script.MAX_CELLS for x in self.widths(out)), out)
        self.assertIn("{P}", out)

    def test_written_lines_are_kept_and_long_ones_split(self):
        out = script.wrap("Short.\nThis second line is much too long to fit in the box.", PAIRS)
        self.assertTrue(out.startswith("Short.\n"))
        self.assertGreater(out.count("\n"), 1)

    def test_label_is_kept(self):
        out = script.wrap("{>Capt}Everyone, gather round, practice starts in five minutes!", PAIRS)
        self.assertTrue(out.startswith("{>Capt}Everyone"))
        self.assertEqual(script.loose_structure(out), "label>/")

    def test_unbreakable_word_is_reported(self):
        with self.assertRaisesRegex(ValueError, "px wide"):
            prepare("A" * 34)

    def test_proportional_lines_hold_more_letters(self):
        line = "Hey, she just looked right at you!"      # 34 letters
        self.assertGreater(script.encode_english(line, PAIRS)[1][0], script.MAX_CELLS)
        self.assertEqual(prepare(line)[2], line)          # fits in px, not wrapped
        with self.assertRaisesRegex(ValueError, "cells wide"):
            prepare(line, original="あ", file="CDROM/EXEDIR/NAME_ENT.EXN")


class CeilingTest(unittest.TestCase):
    def test_line_ceiling(self):
        prepare("\n".join("x" for _ in range(timing.MAX_LINES)))
        with self.assertRaisesRegex(ValueError, "too long for one box"):
            prepare("\n".join("x" for _ in range(timing.MAX_LINES + 1)))

    def test_byte_ceiling(self):
        line = "abcdefghijklmnopqrstuvwxyz"
        text = "\n".join([line] * 17)          # 17 * 27 - 1 = 458 bytes
        with self.assertRaisesRegex(ValueError, "too long for one box"):
            prepare(text)
        prepare("\n".join([line] * 16))       # 431 bytes

    def test_second_renderer_has_a_lower_byte_ceiling(self):
        self.assertEqual(timing.max_bytes("CDROM/EXEDIR/TEL.EXN"), 255)
        self.assertEqual(timing.max_bytes(DATE), timing.MAX_BYTES)

    def test_every_translation_is_within_its_ceilings(self):
        import json
        for path in sorted((Path(__file__).resolve().parent.parent / "translation").glob("*.json")):
            doc = json.loads(path.read_text(encoding="utf-8"))
            for block in doc.get("dialogue", []):
                for x in block["lines"]:
                    if x["text"]:
                        patcher.prepare_dialogue(block["file"], int(x["offset"], 0), x["original"],
                                                 x["text"], PAIRS,
                                                 block.get("max_cells", script.MAX_CELLS))


if __name__ == "__main__":
    unittest.main()
