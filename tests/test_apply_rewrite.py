import json
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "tools"))
import apply_rewrite  # noqa: E402

DOC = """{
  "description": "x",
  "strings": [{"file": "CDROM/A.EXN", "offset": "0x10", "original": "a", "text": "keep"}],
  "dialogue": [{
    "file": "CDROM/S/A.BIN", "base": "0x80198000",
    "lines": [
      {"offset": "0x10", "original": "J1", "text": "Well then, let's go."},
      {"offset": "0x40", "original": "J1", "text": "Well then, let's go."},
      {"offset": "0x80", "original": "J2", "text": "Old"}
    ]}, {
    "file": "CDROM/S/B.BIN", "base": "0x80198000",
    "lines": [{"offset": "0x10", "original": "J1", "text": "Well then, let's go."}]
  }]
}
"""


class ApplyRewriteTest(unittest.TestCase):
    def test_sets_and_propagates_within_block(self):
        new, n = apply_rewrite.apply(DOC, {"0x10": "Let's go!", "0x80": "New"}, "CDROM/S/A.BIN")
        d = json.loads(new)
        a, b = d["dialogue"]
        self.assertEqual([l["text"] for l in a["lines"]], ["Let's go!", "Let's go!", "New"])
        self.assertEqual(b["lines"][0]["text"], "Well then, let's go.")
        self.assertEqual(d["strings"][0]["text"], "keep")
        self.assertEqual(n, 3)
        # formatting outside the changed values is untouched
        self.assertEqual(new.replace("Let's go!", "Well then, let's go.").replace('"New"', '"Old"'), DOC)

    def test_exact(self):
        new, n = apply_rewrite.apply(DOC, {"0x10": "Go."}, "CDROM/S/A.BIN", exact=True)
        self.assertEqual(n, 1)
        self.assertEqual(json.loads(new)["dialogue"][0]["lines"][1]["text"], "Well then, let's go.")

    def test_conflicting_copies_refused(self):
        doc = DOC.replace('"offset": "0x80", "original": "J2", "text": "Old"',
                          '"offset": "0x80", "original": "J1", "text": "Well then, let\'s go."')
        # 0x10, 0x40, 0x80 are copies; two different English for two of them leaves 0x40 ambiguous
        with self.assertRaises(ValueError):
            apply_rewrite.apply(doc, {"0x10": "Go!", "0x80": "Let's go."}, "CDROM/S/A.BIN")
        new, n = apply_rewrite.apply(doc, {"0x10": "Go!", "0x80": "Let's go."}, "CDROM/S/A.BIN", exact=True)
        self.assertEqual(n, 2)

    def test_single_block_skips_same_offset_strings_entry(self):
        doc = DOC.replace('}, {\n    "file": "CDROM/S/B.BIN", "base": "0x80198000",\n'
                          '    "lines": [{"offset": "0x10", "original": "J1", "text": "Well then, let\'s go."}]\n  ', '')
        self.assertEqual(len(json.loads(doc)["dialogue"]), 1)
        # the strings entry at 0x10 comes first in the file and must stay as it is
        new, n = apply_rewrite.apply(doc, {"0x10": "Go!"})
        d = json.loads(new)
        self.assertEqual(d["strings"][0]["text"], "keep")
        self.assertEqual(d["dialogue"][0]["lines"][0]["text"], "Go!")

    def test_block_found_after_strings_with_same_file(self):
        doc = DOC.replace('"strings": [{"file": "CDROM/A.EXN"', '"strings": [{"file": "CDROM/S/A.BIN"')
        new, n = apply_rewrite.apply(doc, {"0x80": "New"}, "CDROM/S/A.BIN")
        d = json.loads(new)
        self.assertEqual(d["dialogue"][0]["lines"][2]["text"], "New")
        self.assertEqual(d["strings"][0]["text"], "keep")

    def test_ambiguous_offset_needs_block(self):
        with self.assertRaises(ValueError):
            apply_rewrite.apply(DOC, {"0x10": "Go."})

    def test_unknown_offset(self):
        with self.assertRaises(ValueError):
            apply_rewrite.apply(DOC, {"0x99": "Go."}, "CDROM/S/A.BIN")


if __name__ == "__main__":
    unittest.main()
