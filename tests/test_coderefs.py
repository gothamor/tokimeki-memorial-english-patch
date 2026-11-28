"""Code references to strings (tokipatch/coderefs.py) and moving them to the bank."""

import struct
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

from tokipatch import coderefs, font, mips, patcher, segment  # noqa: E402
from tokipatch.iso9660 import Entry  # noqa: E402

BASE = 0x80040800                       # the EXE's file offset 0
CODE = BASE + 0x100
STRING = BASE + 0x800                   # the string the code addresses
SYMS = {"S": STRING, "S2": STRING + 0x10, "ADD_TEXT": 0x8004E788, "STRCPY": 0x800AE0F0,
        "OTHER": 0x80051234}


def image(source: str) -> bytes:
    code = mips.assemble(source, CODE, SYMS)
    data = bytearray(0x900)
    data[0x100:0x100 + len(code)] = code
    data[0x800:0x80C] = "テストです".encode("shift_jis") + b"\0\0"
    return bytes(data)


def refs(source: str):
    return coderefs.CodeIndex(image(source), BASE).references(STRING)


class ReferenceTest(unittest.TestCase):
    def test_simple_pair(self):
        ok, bad = refs("""
            lui   a3, %hi(S)
            addiu a3, a3, %lo(S)
            jal   ADD_TEXT
            nop
            jr    ra
            nop""")
        self.assertEqual(bad, [])
        self.assertEqual(len(ok), 1)
        self.assertEqual((ok[0].kind, ok[0].call, ok[0].copied, ok[0].indexed),
                         ("addiu", "0x8004e788", "", False))

    def test_use_in_a_call_delay_slot(self):
        ok, bad = refs("""
            lui   a1, %hi(S)
            jal   STRCPY
            addiu a1, a1, %lo(S)
            jr    ra
            nop""")
        self.assertEqual((len(ok), bad), (1, []))
        self.assertEqual(ok[0].copied, "strcpy")

    def test_shared_lui(self):
        ok, bad = refs("""
            lui   t0, %hi(S)
            addiu a0, t0, %lo(S)
            addiu a1, t0, %lo(S2)
            jal   OTHER
            nop
            jr    ra
            nop""")
        self.assertEqual(ok, [])
        self.assertIn("shared", bad[0].reason)

    def test_both_sides_of_a_branch(self):
        # The register is read after the branch on one side only: still one read.
        ok, bad = refs("""
            lui   a3, %hi(S)
            beqz  v0, skip
            nop
            addiu a3, a3, %lo(S)
            jal   ADD_TEXT
            nop
        skip:
            jr    ra
            nop""")
        self.assertEqual((len(ok), bad), (1, []))

    def test_lui_in_a_delay_slot(self):
        ok, bad = refs("""
            beqz  v0, there
            lui   a3, %hi(S)
            jr    ra
            nop
        there:
            addiu a3, a3, %lo(S)
            jal   ADD_TEXT
            nop
            jr    ra
            nop""")
        self.assertEqual((len(ok), bad), (1, []))

    def test_branch_into_the_paths(self):
        ok, bad = refs("""
            b     middle
            nop
            lui   a3, %hi(S)
        middle:
            addiu a3, a3, %lo(S)
            jal   ADD_TEXT
            nop
            jr    ra
            nop""")
        self.assertEqual(ok, [])
        self.assertIn("branches into", bad[0].reason)

    def test_indexed_table(self):
        ok, bad = refs("""
            lui   v0, %hi(S)
            addiu v0, v0, %lo(S)
            addu  v0, v0, t1
            jal   ADD_TEXT
            move  a3, v0
            jr    ra
            nop""")
        self.assertEqual((len(ok), bad), (1, []))
        self.assertTrue(ok[0].indexed)

    def test_returned_in_v0(self):
        ok, bad = refs("""
            lui   v0, %hi(S)
            jr    ra
            nop""")
        self.assertEqual(ok, [])
        self.assertTrue(bad)

    def test_repoint(self):
        data = bytearray(image("""
            lui   a3, %hi(S)
            addiu a3, a3, %lo(S)
            jal   ADD_TEXT
            nop"""))
        (ref,), _ = coderefs.CodeIndex(bytes(data), BASE).references(STRING)
        for target in (0x800F34B0, 0x800F8004):     # low half below and above 0x8000
            coderefs.repoint(data, ref, target)
            hi = struct.unpack_from("<I", data, 4 * ref.lui)[0] & 0xFFFF
            lo = struct.unpack_from("<I", data, 4 * ref.use)[0] & 0xFFFF
            self.assertEqual(((hi << 16) + (lo - 0x10000 if lo & 0x8000 else lo)) & 0xFFFFFFFF, target)


class BankStringTest(unittest.TestCase):
    """A `strings` patch too long for its place moves to the bank."""

    def setup(self, source: str):
        data = bytearray(image(source))
        edit = patcher.FileEdit(Entry(font.EXE, 0, len(data), False), bytes(data), data)
        seg = segment.Segment()
        bank = patcher.CodeBank(seg, {font.EXE: edit.entry}, lambda p: edit.original,
                                lambda p, s: edit)
        return edit, seg, bank

    def patch(self, text, **kw):
        return patcher.StringPatch(font.EXE, STRING - BASE, "テストです", text, "test", **kw)

    def test_long_text_goes_to_the_bank(self):
        edit, seg, bank = self.setup("""
            lui   a3, %hi(S)
            addiu a3, a3, %lo(S)
            jal   ADD_TEXT
            nop""")
        patcher.apply_string(self.patch("This is much longer than the slot"), edit,
                             font.PairEncoder(), bank)
        self.assertEqual(seg.bank_strings, 1)
        self.assertEqual(bytes(edit.data[0x800:0x80A]), "テストです".encode("shift_jis"))
        (ref,), _ = coderefs.CodeIndex(bytes(edit.data), BASE).references(segment.ADDR + segment.HEADER)
        self.assertEqual(ref.call, "0x8004e788")

    def test_fitting_text_stays(self):
        edit, seg, bank = self.setup("""
            lui   a3, %hi(S)
            addiu a3, a3, %lo(S)
            jal   ADD_TEXT
            nop""")
        patcher.apply_string(self.patch("Test"), edit, font.PairEncoder(), bank)
        self.assertEqual(seg.bank_strings, 0)

    def test_copied_needs_a_limit(self):
        source = """
            lui   a1, %hi(S)
            jal   STRCPY
            addiu a1, a1, %lo(S)"""
        edit, seg, bank = self.setup(source)
        with self.assertRaisesRegex(ValueError, "copy_limit"):
            patcher.apply_string(self.patch("This is much longer than the slot"), edit,
                                 font.PairEncoder(), bank)
        edit, seg, bank = self.setup(source)
        patcher.apply_string(self.patch("This is much longer than the slot", copy_limit=40),
                             edit, font.PairEncoder(), bank)
        self.assertEqual(seg.bank_strings, 1)

    def test_unknown_caller_needs_bank_true(self):
        source = """
            lui   a0, %hi(S)
            jal   OTHER
            addiu a0, a0, %lo(S)"""
        edit, seg, bank = self.setup(source)
        with self.assertRaisesRegex(ValueError, "bank"):
            patcher.apply_string(self.patch("This is much longer than the slot"), edit,
                                 font.PairEncoder(), bank)
        edit, seg, bank = self.setup(source)
        patcher.apply_string(self.patch("This is much longer than the slot", bank=True),
                             edit, font.PairEncoder(), bank)
        self.assertEqual(seg.bank_strings, 1)
        self.assertTrue(any("check it on screen" in line for line in edit.log))

    def test_shared_lui_is_refused(self):
        edit, seg, bank = self.setup("""
            lui   t0, %hi(S)
            addiu a0, t0, %lo(S)
            addiu a1, t0, %lo(S2)
            jal   ADD_TEXT
            nop""")
        with self.assertRaisesRegex(ValueError, "shared"):
            patcher.apply_string(self.patch("This is much longer than the slot"), edit,
                                 font.PairEncoder(), bank)


EXE = ROOT / "extracted" / "SLPM_86.053"


@unittest.skipUnless(EXE.is_file(), "needs extracted/SLPM_86.053")
class GameCodeTest(unittest.TestCase):
    def test_known_sites(self):
        # game-internals §10: the save screen's prompt and its title.
        ix = coderefs.CodeIndex(EXE.read_bytes(), BASE)
        (prompt,), bad = ix.references(BASE + 0x6F80C)
        self.assertEqual((bad, prompt.call, 4 * prompt.lui + BASE), ([], "0x8004e788", 0x8005C034))
        (title,), bad = ix.references(BASE + 0x6F7EC)
        self.assertEqual((bad, title.call), ([], "0x80066104"))


if __name__ == "__main__":
    unittest.main()
