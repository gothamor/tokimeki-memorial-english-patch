"""Exercise the same packaging step for test builds and drafts."""

import hashlib
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools" / "release"))
from assemble import assemble, PACKAGES


class ReleaseTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.stage = self.root / "stage"
        (self.root / "release-notes.md").write_text("Version {{VERSION}}")
        for platform, name in PACKAGES.items():
            folder = self.root / ("TokimekiPatcher-1.2-" + platform)
            folder.mkdir()
            data = platform.encode()
            (folder / name).write_bytes(data)
            line = f"{hashlib.sha256(data).hexdigest()}  {name}\r\n"
            (folder / "SHA256SUMS.txt").write_bytes(line.encode())
        self.exe = self.root / "TokimekiPatcher-1.2-windows-x64" / "TokimekiPatcher.exe"

    def build(self):
        assemble("1.2", self.root, self.stage, self.root)

    def test_full_build(self):
        self.exe.with_suffix(".pdb").write_bytes(b"private symbols")
        self.build()
        dist = self.stage / "dist"
        self.assertEqual({p.name for p in dist.iterdir()},
                         set(PACKAGES.values()) | {"update.ini", "SHA256SUMS.txt"})
        manifest = (dist / "update.ini").read_text().splitlines()
        sums = (dist / "SHA256SUMS.txt").read_text().splitlines()
        notes = (self.stage / "notes.md").read_text()
        self.assertTrue(notes.startswith("Version 1.2"))
        self.assertIn("tag=v1.2", manifest)
        self.assertIn("version=1.2", manifest)
        self.assertEqual(len(sums), 4)
        for platform, name in PACKAGES.items():
            data = (dist / name).read_bytes()
            digest = hashlib.sha256(data).hexdigest()
            self.assertIn(f"{platform}={name} {len(data)} {digest}", manifest)
            self.assertIn(f"{digest}  {name}", sums)
            self.assertIn(digest, notes)

    def test_specific_notes(self):
        (self.root / "release-notes").mkdir()
        (self.root / "release-notes/v1.2.md").write_text("New in {{VERSION}}")
        self.build()
        self.assertTrue((self.stage / "notes.md").read_text().startswith("New in 1.2"))

    def test_missing_package(self):
        self.exe.unlink()
        with self.assertRaises(FileNotFoundError):
            self.build()

    def test_bad_checksum(self):
        self.exe.write_bytes(b"corrupt")
        with self.assertRaises(ValueError):
            self.build()

    def test_empty_package_with_matching_checksum(self):
        self.exe.write_bytes(b"")
        self.exe.with_name("SHA256SUMS.txt").write_text(hashlib.sha256(b"").hexdigest() + "  " + self.exe.name)
        with self.assertRaises(ValueError):
            self.build()
