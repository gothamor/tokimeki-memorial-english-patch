"""Proportional dialogue text (tokipatch/vwf.py) and its MIPS twin (renderer.py)."""

import random
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

from tokipatch import font, pairfont, renderer, script, vwf  # noqa: E402

CHARS = [chr(c) for c in range(0x20, 0x7F) if pairfont.supported(chr(c))]


def samples(n=300, seed=7):
    rnd = random.Random(seed)
    out = ["".join(CHARS), "Hey, she just looked at you!", "KNRX knrx && kx"]
    for _ in range(n):
        out.append("".join(rnd.choice(CHARS + [" "] * 6) for _ in range(rnd.randint(1, 40))))
    return out


class LayoutTest(unittest.TestCase):
    def test_parts_fit_their_sprite(self):
        for text in samples():
            data = font.PairEncoder().encode(text)
            for s, col, left, rows, first, last in vwf.layout(vwf.run_glyphs(data, 0)):
                self.assertGreaterEqual(col + first, 0, text)
                self.assertLessEqual(col + last, vwf.SPRITE - 1, text)
                self.assertLess(col, vwf.SLICE, text)

    def test_splits_avoid_the_next_sprites_shadow(self):
        # Slice s is drawn over slice s+1 with a +1,+1 shadow: ink at the split
        # column with ink diagonally below it after the split gets shaded.
        # None may be shaded when a column allows it, at most one otherwise.
        def shaded(rows, left, gx):
            return sum(1 for y in range(11)
                       if (rows[y] << left) & (0x800 >> gx)
                       and (rows[y + 1] << left) & (0x800 >> (gx + 1)))

        for text in samples():
            data = font.PairEncoder().encode(text)
            parts = vwf.layout(vwf.run_glyphs(data, 0))
            for a, b in zip(parts, parts[1:]):
                if b[4] == 0 or a[3] is not b[3]:
                    continue
                rows, left, gx, col = a[3], a[2], a[5], a[1]
                width = vwf.ink(rows)[1]
                safe = [g for g in (15 - col, 14 - col, 13 - col)
                        if 0 <= g <= width - 2 and not shaded(rows, left, g)]
                self.assertLessEqual(shaded(rows, left, gx), 0 if safe else 1, f"{text!r}: split at {gx}")

    def test_no_glyph_is_moved(self):
        # Every letter, wherever it crosses a sprite's edge, has a split column
        # that shades at most one pixel, so no letter is moved (no gap).
        for code in range(0x21, 0x7F):
            ch = chr(code)
            if not pairfont.supported(ch):
                continue
            rows = vwf.letter_rows(code - 0x20)
            left, width = vwf.ink(rows)
            for col in range(17 - width, 14):
                self.assertIsNotNone(vwf.split_column(rows, left, width, col), (ch, col))

    def test_text_fits_its_slots(self):
        for text in samples():
            data = font.PairEncoder().encode(text)
            codes = len(data) // 2
            self.assertLessEqual(vwf.extent(data), vwf.SLICE * codes)
            for part in vwf.layout(vwf.run_glyphs(data, 0)):
                self.assertLess(part[0], codes, text)

    def test_never_wider_than_pairs(self):
        for text in samples():
            px = script.pixel_widths(text, font.PairEncoder())[0]
            cells = script.encode_english(text, font.PairEncoder())[1][0]
            self.assertLessEqual(px, script.px_limit(cells) if cells else 0, text)

    def test_pad_takes_no_room(self):
        self.assertEqual(vwf.text_width("abc"), vwf.text_width("abc" + vwf.PAD))
        self.assertFalse(pairfont.supported(vwf.PAD))
        self.assertTrue(font.PairEncoder().encode("abc").endswith(bytes([ord(vwf.PAD) | 0x80])))

    def test_font_covers_every_supported_letter(self):
        # The whole 5x12 font goes into the extension segment.
        table = renderer.narrow_font()
        self.assertEqual(len(table), renderer.CHAR_COUNT * renderer.ENTRY_BYTES)
        for code in range(0x20, 0x7F):
            entry = table[(code - 0x20) * 8:(code - 0x19) * 8]
            if pairfont.supported(chr(code)) and chr(code) != " ":
                self.assertTrue(any(entry), chr(code))


@unittest.skipUnless((ROOT / "extracted" / "SLPM_86.053").is_file(), "needs extracted/SLPM_86.053")
class MipsTest(unittest.TestCase):
    def test_hook_matches_the_reference(self):
        out = subprocess.run([sys.executable, str(ROOT / "tools" / "check_renderer.py"), "--quick"],
                             capture_output=True, text=True)
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)


if __name__ == "__main__":
    unittest.main()
