"""Tests for the .tkp patch bundle used by the native app (tokipatch/bundle.py).

Run with: python -m unittest discover tests

The disc-gated test runs only when the original disc image is found, either
at the usual folder in the repo or via TOKI_CUE=<path to .cue>.
"""

from __future__ import annotations

import os
import sys
import unittest
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

from tokipatch import bundle  # noqa: E402
from tokipatch.cd import DATA_OFFSET, DATA_SIZE, Track  # noqa: E402

COMMITTED = bundle.DEFAULT_OUTPUT
DISC_NAME = "Tokimeki Memorial - Forever with You (Japan) (PlayStation the Best)"


def find_cue():
    env = os.environ.get("TOKI_CUE")
    if env:
        return Path(env)
    cue = ROOT / DISC_NAME / f"{DISC_NAME}.cue"
    return cue if cue.is_file() else None


def synthetic() -> bundle.Bundle:
    old = bytes(range(256)) * 8
    new = bytearray(old)
    new[10:14] = b"ABCD"
    new[2000] = 0x7F
    sectors = [
        bundle.SectorPatch(30, zlib.crc32(old), zlib.crc32(new), bundle.diff_runs(old, bytes(new))),
        bundle.SectorPatch(31, 1, 2, [bundle.Run(0, b"\x01"), bundle.Run(2047, b"\x02")]),
        # A grown file's sector: user data copied from LBA 30, then a run.
        bundle.SectorPatch(35, 3, zlib.crc32(b"Z" + old[1:]), [bundle.Run(0, b"Z")],
                           source=30, source_crc=zlib.crc32(old), subheader=b"\0\0\x89\0"),
    ]
    return bundle.Bundle(2352 * 40, 0x12345678, 0x9ABCDEF0, bytes(range(32)), sectors)


class DiffTest(unittest.TestCase):
    def test_runs_hold_only_changed_bytes(self):
        old = b"aaaaXaaaaYY"
        new = b"aaaaZaaabbY"
        runs = bundle.diff_runs(old, new)
        self.assertEqual([(r.offset, r.data) for r in runs], [(4, b"Z"), (8, b"bb")])
        for r in runs:   # no byte equal to the original is ever stored
            self.assertTrue(all(old[r.offset + i] != b for i, b in enumerate(r.data)))

    def test_identical_has_no_runs(self):
        self.assertEqual(bundle.diff_runs(b"same", b"same"), [])


class FormatTest(unittest.TestCase):
    def test_round_trip(self):
        b = synthetic()
        raw = bundle.encode(b)
        back = bundle.decode(raw)
        self.assertEqual(back, b)
        self.assertEqual(raw[:4], b"TKPB")
        self.assertEqual(len(raw), bundle.HEADER.size + 3 * bundle.SECTOR.size
                         + 5 * bundle.RUN.size + 8 + 4)

    def test_apply_matches_new_data(self):
        b = synthetic()
        old = bytes(range(256)) * 8
        patched = b.apply_to_data(30, old)
        self.assertEqual(zlib.crc32(patched), b.sectors[0].patched_crc)

    def test_copy_starts_from_the_source(self):
        b = synthetic()
        old = bytes(range(256)) * 8
        patched = b.apply_to_data(35, bytes(2048), source=old)
        self.assertEqual(zlib.crc32(patched), b.sectors[2].patched_crc)
        sector = bytearray(2352)
        sector[0x0F] = 2
        source = bytearray(sector)
        source[DATA_OFFSET:DATA_OFFSET + DATA_SIZE] = old
        out = bundle.patched_sector(bytes(sector), b.sectors[2], bytes(source))
        self.assertEqual(out[DATA_OFFSET:DATA_OFFSET + DATA_SIZE], patched)
        self.assertEqual(out[0x10:0x18], b"\0\0\x89\0" * 2)

    def test_bad_flags_are_rejected(self):
        raw = bytearray(bundle.encode(synthetic()))
        at = bundle.HEADER.size + bundle.SECTOR.size + 26      # sector 1's flags
        raw[at] = 1                                              # copy, but source == lba
        body = bytes(raw[:-4])
        raw[-4:] = zlib.crc32(body).to_bytes(4, "little")
        with self.assertRaisesRegex(ValueError, "flags"):
            bundle.decode(bytes(raw))

    def test_corruption_is_detected(self):
        raw = bytearray(bundle.encode(synthetic()))
        raw[100] ^= 1
        with self.assertRaisesRegex(ValueError, "corrupt"):
            bundle.decode(bytes(raw))

    def test_truncation_is_detected(self):
        with self.assertRaises(ValueError):
            bundle.decode(bundle.encode(synthetic())[:50])


@unittest.skipUnless(COMMITTED.is_file(), "no committed bundle")
class CommittedBundleTest(unittest.TestCase):
    def setUp(self):
        self.bundle = bundle.decode(COMMITTED.read_bytes())

    def test_bundle_is_up_to_date(self):
        self.assertEqual(
            self.bundle.translation_id.hex(), bundle.translation_id().hex(),
            "app/data/english.tkp is stale: translation/ or tokipatch/ changed since it was made. "
            "Run: python -m tokipatch.bundle <original game.cue>")

    def test_sectors_are_sorted_and_in_range(self):
        lbas = [s.lba for s in self.bundle.sectors]
        self.assertEqual(lbas, sorted(set(lbas)))
        self.assertLess(lbas[-1] * 2352, self.bundle.track_size)
        for s in self.bundle.sectors:
            for r in s.runs:
                self.assertLessEqual(r.offset + len(r.data), DATA_SIZE)


@unittest.skipUnless(COMMITTED.is_file() and find_cue(), "original disc or bundle not available")
class DiscTest(unittest.TestCase):
    def test_name_entry_keeps_sixteen_pixel_cells(self):
        """The picker at 0x80133DDC divides the hand's x offset by 16."""
        from tokipatch.__main__ import parse_cue
        cue = find_cue()
        _, data_name = parse_cue(cue)
        b = bundle.decode(COMMITTED.read_bytes())
        lba = 38378  # NAME_ENT.EXN, game-internals §6d
        with Track(cue.parent / data_name) as track:
            patched = b.apply_to_data(lba, track.read_data(lba))
        # Delay slot of jal set_glyph_advance at 0x801321B4.
        self.assertEqual(patched[0x1B8:0x1BC], bytes.fromhex("10000424"))

    def test_name_entry_abc_keeps_all_symbol_keys(self):
        from tokipatch.__main__ import parse_cue
        cue = find_cue()
        _, data_name = parse_cue(cue)
        b = bundle.decode(COMMITTED.read_bytes())
        # NAME_KAN.NBN, game-internals §6d. Only the first 170 codes move.
        lba = 40383
        with Track(cue.parent / data_name) as track:
            original = track.read_file(lba, 6 * DATA_SIZE)
        patched = b"".join(b.apply_to_data(lba + i, original[i * DATA_SIZE:(i + 1) * DATA_SIZE])
                           for i in range(6))
        start = 0x2548
        end = start + 170 * 2
        keys = patched[start:end].decode("cp932")
        self.assertEqual(keys[:64], "ＡＢＣＤＥＦＧＨＩＪＫＬＭＮＯＰＱＲＳＴＵＶＷＸＹＺ０１２３４５"
                                    "ａｂｃｄｅｆｇｈｉｊｋｌｍｎｏｐｑｒｓｔｕｖｗｘｙｚ６７８９！？")
        self.assertCountEqual(keys, original[start:end].decode("cp932"))
        self.assertEqual(patched[:start], original[:start])
        self.assertEqual(patched[end:], original[end:])

    def test_bundle_matches_disc(self):
        """Every original CRC matches the disc and the runs give the patched CRC."""
        b = bundle.decode(COMMITTED.read_bytes())
        from tokipatch.__main__ import parse_cue
        cue = find_cue()
        _files, data_name = parse_cue(cue)
        track_path = cue.parent / data_name
        self.assertEqual(track_path.stat().st_size, b.track_size)
        with Track(track_path) as track:
            for s in b.sectors:
                user = track.read_sector(s.lba)[DATA_OFFSET:DATA_OFFSET + DATA_SIZE]
                self.assertEqual(zlib.crc32(user), s.original_crc, f"LBA {s.lba}")
                source = None
                if s.source is not None:
                    source = track.read_sector(s.source)[DATA_OFFSET:DATA_OFFSET + DATA_SIZE]
                    self.assertEqual(zlib.crc32(source), s.source_crc, f"LBA {s.lba} <- {s.source}")
                self.assertEqual(zlib.crc32(b.apply_to_data(s.lba, user, source)), s.patched_crc,
                                 f"LBA {s.lba}")


if __name__ == "__main__":
    unittest.main()
