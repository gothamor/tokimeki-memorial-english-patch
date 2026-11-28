"""The extension segment (tokipatch/segment.py) and the dialogue string bank."""

import struct
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

from tokipatch import font, patcher, renderer, segment  # noqa: E402
from tokipatch.iso9660 import Entry  # noqa: E402

EXE = ROOT / "extracted" / "SLPM_86.053"


class SegmentTest(unittest.TestCase):
    def test_image_header(self):
        seg = segment.Segment()
        seg.add(b"\x01\x02\x03\x04\x05")
        image = seg.image()
        self.assertEqual(len(image), segment.SECTOR)
        magic, words, total, zero = struct.unpack_from("<4sIII", image)
        self.assertEqual((magic, words, zero), (segment.MAGIC, 2, 0))
        body = struct.unpack_from("<2I", image, segment.HEADER)
        self.assertEqual(total, sum(body) & 0xFFFFFFFF)
        # The game's read only finishes on data ending in the file trailer.
        self.assertTrue(patcher.has_checksum(image))
        seg.add(bytes(segment.SECTOR - segment.HEADER - segment.TRAILER - 8))
        self.assertEqual(len(seg.image()), segment.SECTOR)
        seg.add(b"x")
        self.assertEqual(len(seg.image()), 2 * segment.SECTOR)
        self.assertTrue(patcher.has_checksum(seg.image()))

    def test_region_fits_between_pools(self):
        self.assertEqual(segment.ADDR, 0x800E94A0 + 2 * 0x5000)   # pool A, two halves of 0x5000
        self.assertLessEqual(segment.ADDR + segment.MAX_SECTORS * segment.SECTOR, segment.END)
        self.assertLessEqual(segment.MAX_SECTORS, segment.FREE_SECTORS)

    def test_strings_are_shared_and_bounded(self):
        seg = segment.Segment()
        a = seg.add_string(b"abc")
        self.assertEqual(seg.add_string(b"abc"), a)
        b = seg.add_string(b"de")
        self.assertEqual(b, a + 4)
        with self.assertRaises(ValueError):
            seg.add(bytes(segment.CAPACITY))

    @unittest.skipUnless(EXE.is_file(), "needs extracted/SLPM_86.053")
    def test_exe_patch(self):
        exe = bytearray(EXE.read_bytes())
        seg = segment.Segment()
        renderer.install(exe, seg)
        base = renderer.EXE_RAM_BASE
        for addr, (_, new) in segment.STRIDE_SITES.items():
            self.assertEqual(bytes(exe[addr - base:addr - base + 4]), new)
        jal = struct.unpack_from("<I", exe, segment.LOADER_SITE - base)[0]
        self.assertEqual(jal >> 26, 3)
        # The font is the segment's last item.
        self.assertTrue(seg.payload.endswith(renderer.narrow_font()))


class BankTest(unittest.TestCase):
    """A file too small for its English: the longest strings go to the bank."""

    BASE = 0x80190000

    def block_and_edit(self, texts):
        jp = ["あいう", "かきく", "さしす"]
        data = bytearray()
        offsets = []
        for j in jp:
            offsets.append(len(data))
            raw = j.encode("shift_jis") + b"\0"
            data += raw + bytes(-len(raw) % 4)
        table = len(data)
        for off in offsets:
            data += struct.pack("<I", self.BASE + off)
        data += bytes(16)
        block = patcher.DialogueBlock("TEST.BIN", self.BASE,
                                      [patcher.DialogueLine(o, j, t) for o, j, t in zip(offsets, jp, texts)],
                                      "test")
        entry = Entry("TEST.BIN", 0, len(data), False)
        return block, patcher.FileEdit(entry, bytes(data), bytearray(data)), table

    def test_overflow_goes_to_the_bank(self):
        texts = ["Hi.", "This one is much too long for the file", "Yo."]
        block, edit, table = self.block_and_edit(texts)
        with self.assertRaises(ValueError):
            patcher.apply_dialogue(block, edit, font.PairEncoder())
        block, edit, table = self.block_and_edit(texts)
        seg = segment.Segment()
        patcher.apply_dialogue(block, edit, font.PairEncoder(), bank=seg)
        self.assertEqual(seg.bank_strings, 1)
        pointers = struct.unpack_from("<3I", edit.data, table)
        self.assertGreaterEqual(pointers[1], segment.ADDR)
        at = pointers[1] - segment.ADDR - segment.HEADER
        self.assertEqual(bytes(seg.payload[at:at + 4]), font.PairEncoder().encode("This"))
        for p in (pointers[0], pointers[2]):
            self.assertTrue(self.BASE <= p < self.BASE + len(edit.data))

    def test_fitting_blocks_dont_use_the_bank(self):
        block, edit, _ = self.block_and_edit(["Hi.", "Yo.", "Ok."])
        seg = segment.Segment()
        patcher.apply_dialogue(block, edit, font.PairEncoder(), bank=seg)
        self.assertEqual(seg.bank_strings, 0)


if __name__ == "__main__":
    unittest.main()
