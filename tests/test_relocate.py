"""Where files are loaded from (tokipatch/loadmap.py) and growing them (relocate.py)."""

import struct
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "tests"))

from tokipatch import loadmap, mips, patcher, relocate  # noqa: E402
from tokipatch.cd import DATA_SIZE, Track  # noqa: E402
from tokipatch.iso9660 import list_files  # noqa: E402
from test_bundle import find_cue  # noqa: E402

BASE = loadmap.OVERLAY_BASE
SYMS = {"READ": loadmap.READ, "OTHER": 0x80051234}


def overlay(source: str) -> loadmap.CodeFile:
    return loadmap.CodeFile("TEST.EXN", mips.assemble(source, BASE, SYMS), BASE)


def scan(source: str, starts=(44577,)) -> loadmap.LoadMap:
    return loadmap.scan([overlay(source)], starts)


class LoadMapTest(unittest.TestCase):
    def test_a_typical_load(self):
        m = scan("""
            lui   a1, 0x8019
            ori   a1, a1, 0x8000
            addiu a0, zero, 4
            jal   READ
            ori   a2, zero, 44577
            jr    ra
            nop""")
        (r,) = m.reads
        self.assertEqual((r.count.value, r.buffer.value, r.lba.value), (4, 0x80198000, 44577))
        self.assertEqual((r.lba.kind, r.lba.at, r.count.at), ("ori", BASE + 16, BASE + 8))
        self.assertEqual(m.constants, {})       # the read's own arguments aren't "other"
        self.assertEqual(len(m.sites(44577, 4)), 1)

    def test_a_lui_pair_lba(self):
        m = scan("""
            lui   a2, 4
            ori   a2, a2, 0x8D7E
            jal   READ
            addiu a0, zero, 2
            jr    ra
            nop""", starts=())
        (r,) = m.reads
        self.assertEqual((r.lba.kind, r.lba.value, r.lba.lui), ("lui", 0x48D7E, BASE))

    def test_a_branch_target_stops_the_search(self):
        m = scan("""
            ori   a2, zero, 44577
            addiu a0, zero, 4
        join:
            jal   READ
            nop
            beq   v0, zero, join
            nop""")
        (r,) = m.reads
        self.assertIsNone(r.lba)                # another path reaches the call
        self.assertEqual(len(m.unresolved()), 1)

    def test_other_constants_are_reported(self):
        m = scan("""
            ori   t0, zero, 44577
            jal   OTHER
            nop
            jr    ra
            nop""")
        self.assertEqual([(c.kind, c.at) for c in m.constants[44577]], [("ori", BASE)])

    def test_table_words(self):
        code = overlay("jr ra\nnop")
        data = code.data + struct.pack("<II", 44577, 12)
        m = loadmap.scan([loadmap.CodeFile("TEST.EXN", data, BASE)], [44577])
        self.assertEqual([(c.kind, c.at) for c in m.constants[44577]], [("word", BASE + 8)])


class RecordTest(unittest.TestCase):
    def test_both_endian_fields(self):
        data = bytearray(40)
        relocate.set_record(data, 0, 37898, 5 * DATA_SIZE)
        self.assertEqual(struct.unpack_from("<I", data, 2)[0], 37898)
        self.assertEqual(struct.unpack_from(">I", data, 6)[0], 37898)
        self.assertEqual(struct.unpack_from("<I", data, 10)[0], 10240)
        self.assertEqual(struct.unpack_from(">I", data, 14)[0], 10240)

    def test_subheaders_end_the_file(self):
        self.assertEqual(relocate.subheaders(3), [relocate.SUBHEADER_DATA] * 2 + [relocate.SUBHEADER_LAST])


@unittest.skipUnless(find_cue(), "original disc not available")
class DiscTest(unittest.TestCase):
    """Growing EVENT_AS.BIN (Yuko's events) on the real disc, as tested on screen."""

    @classmethod
    def setUpClass(cls):
        from tokipatch.__main__ import parse_cue
        cue = find_cue()
        _files, data_name = parse_cue(cue)
        cls.track = Track(cue.parent / data_name)

    @classmethod
    def tearDownClass(cls):
        cls.track.close()

    def plan(self, **grow):
        g = relocate.GrowPatch(file="CDROM/SERIFU/EVENT_AS.BIN", sectors=5, source="test", **grow)
        return {e.entry.path: e for e in patcher.plan(self.track, [], [], [], [], [g])}

    def test_grow(self):
        edits = self.plan()
        ev = edits["CDROM/SERIFU/EVENT_AS.BIN"]
        self.assertEqual((ev.moved_to, len(ev.data)), (37898, 5 * DATA_SIZE))
        self.assertEqual(bytes(ev.data[-4:-2]), struct.pack(">H", sum(ev.data[:-4]) & 0xFFFF))
        self.assertEqual(bytes(ev.data[-2:]), b"\x12\x10")
        self.assertEqual(bytes(ev.data[:len(ev.original) - 4]), bytes(ev.original[:-4]))
        # Every overlay that loads it: the new LBA and count.
        for name, lba_at in (("DATE.EXN", 0x8014C920), ("GEKO.EXN", 0x801390A0),
                             ("SHOUGATU.EXN", 0x8013D4D8), ("SHUGAKU.EXN", 0x80137824)):
            data = edits[f"CDROM/EXEDIR/{name}"].data
            ori, addiu = (struct.unpack_from("<I", data, at - BASE)[0] for at in (lba_at, lba_at - 8))
            self.assertEqual(ori, 0x34060000 | 37898, name)                # ori a2, zero, 37898
            self.assertEqual(addiu, 0x24040005, name)                      # addiu a0, zero, 5
        # The directory record.
        files = list_files(self.track)
        parent, at = relocate.find_record(
            lambda p: self.track.read_file(files[p].lba, files[p].size), files, "CDROM/SERIFU/EVENT_AS.BIN")
        d = edits[parent].data
        self.assertEqual(struct.unpack_from("<II", d, at + 2)[0], 37898)
        self.assertEqual(struct.unpack_from("<I", d, at + 10)[0], 5 * DATA_SIZE)

    def test_listed_refs_must_exist(self):
        with self.assertRaisesRegex(ValueError, "isn't one"):
            self.plan(refs=["GEKO.EXN:0x80132000"])

    def test_room_is_checked(self):
        g = relocate.GrowPatch(file="CDROM/SERIFU/EVENT_AS.BIN", sectors=60, source="test")
        with self.assertRaisesRegex(ValueError, "no other read"):
            patcher.plan(self.track, [], [], [], [], [g])

    def test_a_file_with_other_references_is_refused(self):
        g = relocate.GrowPatch(file="CDROM/EXEDIR/GEKO.EXN", sectors=97, source="test")
        with self.assertRaisesRegex(ValueError, "outside read calls"):
            patcher.plan(self.track, [], [], [], [], [g])


if __name__ == "__main__":
    unittest.main()
