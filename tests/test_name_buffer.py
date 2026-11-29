"""The {G} buffer's move to the extension segment's writable tail.

{G} (the girl's name with its suffix) lived at 0x800CA190, 12 bytes with the
banner buffer 0x800CA19C after it, too small for "Tatebayashi-san".
translation/character_names.json moves it to segment.G_BUFFER with `bytes`
patches on every `lui` pair that builds the old address (game-internals
§6e, §10). These tests prove that list is whole: a pair left out would read
the speaker label's tail, which now owns the old room.
"""

import json
import struct
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

from tokipatch import segment  # noqa: E402

EXTRACTED = ROOT / "extracted"
OLD, OLD_SIZE = 0x800CA190, 12
EXE_BASE, OVERLAY_BASE = 0x80040800, 0x80132000
NEVER_LOADED = ("EVENT.EXN", "GYOZI.EXN")      # game-internals §3
LOADS = set(range(0x20, 0x27)) | set(range(0x28, 0x2F))
ADDIU, ORI, LUI = 0x09, 0x0D, 0x0F


def code_files():
    yield "SLPM_86.053", EXTRACTED / "SLPM_86.053", EXE_BASE
    for path in sorted((EXTRACTED / "CDROM" / "EXEDIR").glob("*.EXN")):
        if path.name not in NEVER_LOADED:
            yield f"CDROM/EXEDIR/{path.name}", path, OVERLAY_BASE


def builds(words, lo, hi, base):
    """(lui, use) word indexes of every `lui r, %hi` whose register (or an
    `addu` of it into the same register) reaches an addiu/ori/load/store
    with a low half in [lo, hi) within 40 instructions, before r is set
    again. Deliberately looser than coderefs: it doesn't follow branches,
    so it also sees uses coderefs can't attribute (an indexed lbu)."""
    found = []
    want_hi = ((OLD + 0x8000) >> 16) & 0xFFFF
    for i, w in enumerate(words):
        if w >> 26 != LUI or w & 0xFFFF != want_hi:
            continue
        reg = (w >> 16) & 31
        for j in range(i + 1, min(i + 40, len(words))):
            x = words[j]
            op, rs, rt = x >> 26, (x >> 21) & 31, (x >> 16) & 31
            if rs == reg and (op in (ADDIU, ORI) or op in LOADS):
                imm = x & 0xFFFF
                addr = (want_hi << 16) + (imm - 0x10000 if imm & 0x8000 and op != ORI else imm)
                if lo <= addr & 0xFFFFFFFF < hi:
                    found.append((i, j))
                if op in (ADDIU, ORI) or (op in LOADS and op < 0x28):
                    if rt == reg:
                        break           # the register now holds something else
            elif op == LUI and rt == reg:
                break
    return found


@unittest.skipUnless((EXTRACTED / "SLPM_86.053").is_file(), "needs extracted/")
class NameBufferTest(unittest.TestCase):
    def setUp(self):
        doc = json.loads((ROOT / "translation" / "character_names.json").read_text(encoding="utf-8"))
        self.patches = {(b["file"], int(b["offset"], 0)): b for b in doc.get("bytes", [])
                        if "{G} buffer" in b.get("comment", "")}

    def test_new_buffer_is_past_the_segment_reads(self):
        self.assertEqual(segment.G_BUFFER, segment.ADDR + segment.MAX_SECTORS * segment.SECTOR)
        self.assertLessEqual(segment.G_BUFFER + segment.G_BUFFER_SIZE, segment.END)
        self.assertGreaterEqual(segment.G_BUFFER_SIZE, len("Tatebayashi#-san") + 1)

    def test_every_build_of_the_old_address_is_moved(self):
        seen = set()
        for name, path, base in code_files():
            data = path.read_bytes()
            words = struct.unpack_from(f"<{len(data) // 4}I", data)
            for lui, use in builds(words, OLD, OLD + OLD_SIZE, base):
                for k in (lui, use):
                    key = (name, 4 * k)
                    with self.subTest(file=name, at=hex(base + 4 * k)):
                        self.assertIn(key, self.patches, "a build of {G}'s old address isn't moved")
                        p = self.patches[key]
                        self.assertEqual(bytes.fromhex(p["original"]), data[4 * k:4 * k + 4])
                    seen.add(key)
                # The pair now builds the new address.
                new_lui = struct.unpack("<I", bytes.fromhex(self.patches[(name, 4 * lui)]["replacement"]))[0]
                new_use = struct.unpack("<I", bytes.fromhex(self.patches[(name, 4 * use)]["replacement"]))[0]
                imm = new_use & 0xFFFF
                addr = ((new_lui & 0xFFFF) << 16) + (imm - 0x10000 if imm & 0x8000 else imm)
                self.assertEqual(addr & 0xFFFFFFFF, segment.G_BUFFER)
                self.assertEqual(new_lui & 0xFFFF0000, words[lui] & 0xFFFF0000)
                self.assertEqual(new_use & 0xFFFF0000, words[use] & 0xFFFF0000)
        self.assertEqual(seen, set(self.patches), "a patch that isn't a build of the old address")
        self.assertEqual(len(seen), 26)     # 13 pairs: EXE 10, GEKO, SHOUGATU, SHUGAKU

    def test_no_pointer_words_into_either_buffer(self):
        for name, path, base in code_files():
            data = path.read_bytes()
            for (w,) in struct.iter_unpack("<I", data[:len(data) // 4 * 4]):
                with self.subTest(file=name):
                    self.assertFalse(OLD <= w < OLD + OLD_SIZE, hex(w))
                    self.assertFalse(segment.WRITABLE <= w < segment.END, hex(w))

    def test_no_code_builds_the_writable_tail(self):
        for name, path, base in code_files():
            data = path.read_bytes()
            words = struct.unpack_from(f"<{len(data) // 4}I", data)
            for i, w in enumerate(words):
                if w >> 26 != LUI or w & 0xFFFF != ((segment.WRITABLE + 0x8000) >> 16) & 0xFFFF:
                    continue
                reg = (w >> 16) & 31
                for x in words[i + 1:i + 40]:
                    op, rs = x >> 26, (x >> 21) & 31
                    if rs == reg and (op in (ADDIU, ORI) or op in LOADS):
                        imm = x & 0xFFFF
                        addr = ((w & 0xFFFF) << 16) + (imm - 0x10000 if imm & 0x8000 and op != ORI else imm)
                        with self.subTest(file=name, at=hex(base + 4 * i)):
                            self.assertFalse(segment.WRITABLE <= addr & 0xFFFFFFFF < segment.END)


if __name__ == "__main__":
    unittest.main()
