import io
import sys
import unittest
from contextlib import redirect_stdout
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
import style_lint  # noqa: E402

FREE = "CDROM/SERIFU/GEKO.BIN"      # free lines, drawn proportionally
FIXED = "CDROM/EXEDIR/TEL.EXN"      # keeps the original's lines, monospaced


def kinds(file, jp, en, offset=0x10):
    return [k for k, _ in style_lint.lint_line(file, offset, jp, en)]


class LintLine(unittest.TestCase):
    def test_clean(self):
        self.assertEqual(kinds(FREE, "あ\nい", "Let's go home together."), [])

    def test_ellipsis_stutter_huh(self):
        self.assertIn("ellipsis", kinds(FREE, "あ", "Well..."))
        self.assertIn("ellipsis", kinds(FREE, "あ", "Well…"))
        self.assertIn("stutter", kinds(FREE, "あ", "I-is that right?"))
        self.assertIn("stutter", kinds(FREE, "あ", "W-what?"))
        self.assertNotIn("stutter", kinds(FREE, "あ", "A well-known x-ray."))
        self.assertIn("huh", kinds(FREE, "あ", "Huh? Where?"))
        self.assertNotIn("huh", kinds(FREE, "あ", "Huhn."))

    def test_stock(self):
        msgs = dict(style_lint.lint_line(FREE, 0, "あ", "Well then, I see. It seems so."))
        self.assertIn("'well then'", msgs["stock"])
        self.assertIn("'i see'", msgs["stock"])
        self.assertIn("'it seems'", msgs["stock"])
        self.assertIn("stock", kinds(FREE, "あ", "I’m in your hands."))
        self.assertNotIn("stock", kinds(FREE, "あ", "I seem fine."))

    def test_copied_breaks(self):
        self.assertIn("breaks", kinds(FREE, "あ\nい", "Then let's\nhurry up."))
        # Different line count: the break is the translator's own.
        self.assertNotIn("breaks", kinds(FREE, "あ\nい\nう", "Then let's\nhurry up."))
        self.assertNotIn("breaks", kinds(FREE, "あ\nい", "Then let's hurry up."))
        # Fixed files and choice lists must keep their lines: not flagged.
        self.assertNotIn("breaks", kinds(FIXED, "あ\nい", "Then let's\nhurry up."))
        self.assertNotIn("breaks", kinds(FREE, "あ{q}い\nう", "Yes{q}No\nmaybe"))
        # A speaker label doesn't count as a line.
        self.assertIn("breaks", kinds(FREE, "{>部長}あ\nい", "{>Capt}Come\non."))

    def test_name_end(self):
        self.assertIn("name-end", kinds(FREE, "あ", "Visit {M}\nsometime."))
        self.assertIn("name-end", kinds(FREE, "あ", "Oh, {G}"))
        self.assertNotIn("name-end", kinds(FREE, "あ", "Oh, {G}."))
        self.assertNotIn("name-end", kinds(FREE, "あ", "{G}, what's up?"))
        self.assertNotIn("name-end", kinds(FIXED, "あ", "Oh, {G}"))      # monospaced
        self.assertNotIn("name-end", kinds(FREE, "あ{q}い", "Go{q}With {G}"))  # options

    def test_honorific(self):
        self.assertIn("honorific", kinds(FREE, "好雄君、よう", "Hey, Yoshio."))
        self.assertNotIn("honorific", kinds(FREE, "好雄君、よう", "Hey, Yoshio-kun."))
        self.assertIn("honorific", kinds(FREE, "{p}君。", "{p}."))
        self.assertNotIn("honorific", kinds(FREE, "{p}君。", "{p}-kun."))
        self.assertIn("honorific", kinds(FREE, "如月未緒さん", "Mio Kisaragi."))
        self.assertNotIn("honorific", kinds(FREE, "片桐先輩！", "Katagiri-senpai!"))
        self.assertNotIn("honorific", kinds(FREE, "先輩！", "Senpai!"))
        # Two needed, one given.
        self.assertIn("honorific", kinds(FREE, "清川さんと虹野さん", "Kiyokawa-san and Nijino."))
        # Not after a name: no honorific needed.
        self.assertNotIn("honorific", kinds(FREE, "お兄ちゃん、皆さん", "Big brother, everyone."))


class LintDoc(unittest.TestCase):
    DOC = {"dialogue": [
        {"file": FREE, "base": "0x0", "lines": [
            {"offset": "0x10", "original": "あ\nい", "text": "Huh...\nwhat?"},
            {"offset": "0x20", "original": "あ", "text": "Fine."},
            {"offset": "0x30", "original": "あ{q}い", "text": "Yes{q}No"},
            {"offset": "0x40", "original": "あ", "text": ""},      # not translated: skipped
        ]},
        {"file": FIXED, "base": "0x0", "lines": [
            {"offset": "0x50", "original": "あ\nい", "text": "I see.\nOkay."},
        ]},
    ], "strings": [{"file": FREE, "offset": "0x0", "original": "あ", "text": "I see..."}]}

    def test_counts_and_rates(self):
        st, warnings = style_lint.lint_doc(self.DOC, "x.json")
        self.assertEqual(st.strings, 4)
        self.assertEqual(st.free, 2)          # 0x10, 0x20 (0x30 is a choice, 0x50 fixed)
        self.assertEqual(st.counts["ellipsis"], 1)
        self.assertEqual(st.counts["huh"], 1)
        self.assertEqual(st.counts["stock"], 1)
        self.assertEqual(st.counts["breaks"], 1)
        self.assertAlmostEqual(st.rate("breaks"), 50.0)
        self.assertAlmostEqual(st.rate("ellipsis"), 25.0)
        self.assertEqual({w[0] for w in warnings}, {0x10, 0x50})

    def test_output_has_no_japanese(self):
        st, warnings = style_lint.lint_doc(self.DOC, "x.json")
        text = style_lint.summary(st) + "".join(m + e for _, _, m, e in warnings)
        self.assertFalse(any(ord(c) > 0x2FFF for c in text))

    def test_all_runs(self):
        buf = io.StringIO()
        with redirect_stdout(buf):
            style_lint.main(["--all"])
        out = buf.getvalue()
        self.assertIn("TOTAL", out)
        self.assertFalse(any(0x3040 <= ord(c) <= 0x9FFF for c in out))


class DraftRewrite(unittest.TestCase):
    def test_current_english(self):
        import draft
        current, src = draft.current_english("CDROM/SERIFU/GEKO.BIN")
        self.assertEqual(src.name, "walk_home.json")
        self.assertTrue(current and all(isinstance(o, int) for o in current))
        current, src = draft.current_english("CDROM/NOT/A_FILE.BIN")
        self.assertEqual((current, src), ({}, None))


if __name__ == "__main__":
    unittest.main()
