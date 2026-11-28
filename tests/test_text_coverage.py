"""Matching traced text to the translation (tools/text_coverage.py)."""

import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "tools"))

import text_coverage as tc  # noqa: E402
from tokipatch import font  # noqa: E402

PAIRS = font.PairEncoder()


class CoverageTest(unittest.TestCase):
    def test_names_match_anything(self):
        line = PAIRS.encode("Hi, ") + b"G" + PAIRS.encode("!")
        pattern = tc.line_pattern(line)
        self.assertTrue(pattern.match(PAIRS.encode("Hi, ") + PAIRS.encode("Yuina") + PAIRS.encode("!")))
        self.assertTrue(pattern.match(PAIRS.encode("Hi, ") + "詩織".encode("shift_jis") + PAIRS.encode("!")))
        self.assertFalse(pattern.match(PAIRS.encode("Bye, Yuina!")))

    def test_brackets(self):
        body = PAIRS.encode("Hey")
        self.assertEqual(tc.strip_brackets("「".encode("shift_jis") + body), body)
        self.assertEqual(tc.strip_brackets("（".encode("shift_jis") + body + "）".encode("shift_jis")), body)
        self.assertEqual(tc.readable(body), "Hey")

    def test_attribution(self):
        a, b, c = ("x.json", "F", 1), ("x.json", "F", 2), ("y.json", "G", 1)
        nlines = {a: 2, b: 1, c: 1}
        # a's two lines both drawn; b and c share a common line, but only
        # x.json had a line no other file has.
        matched = [{(a, 0)}, {(a, 1)}, {(b, 0), (c, 0)}]
        self.assertEqual(tc.attribute(matched, nlines), {a, b})
        # Half a string isn't enough.
        self.assertEqual(tc.attribute([{(a, 0)}], nlines), {a} - {a})


if __name__ == "__main__":
    unittest.main()
