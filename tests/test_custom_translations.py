"""Custom translations, using tiny stand-ins for the disc and its patch plan."""

import contextlib
import io
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from tokipatch import __main__ as cli, bundle, patcher


class CustomTranslationTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.folder = self.root / "My English"
        self.folder.mkdir()
        self.scene = self.folder / "intro.json"
        self.scene.write_text('{"strings": []}\n', encoding="utf8")
        self.cue = self.root / "game.cue"
        self.cue.write_text('FILE "one.bin" BINARY\nTRACK 01 MODE2/2352\n'
                            'FILE "two.bin" BINARY\nTRACK 02 AUDIO\n', encoding="utf8")
        self.track = self.root / "one.bin"
        self.track.write_bytes(bytes(2352))
        self.audio = self.root / "two.bin"
        self.audio.write_bytes(b"audio")
        self.args = [str(self.cue), "--translation-dir", str(self.folder)]

    def test_id_independent_of_location_and_drafts(self):
        other = self.root / "copy"
        other.mkdir()
        (other / "intro.json").write_bytes(b'{"strings": []}\r\n')
        draft = other / "extra"
        draft.mkdir()
        (draft / "ignored.json").write_text("unpublished")
        (other / "previous.tkp").write_bytes(b"old build")
        original = bundle.translation_id(self.folder)
        self.assertEqual(original, bundle.translation_id(other))
        (other / "intro.json").write_text("{}")
        self.assertNotEqual(original, bundle.translation_id(other))

    def test_bad_translation_reports_source_and_leaves_output(self):
        out = self.root / "keep.tkp"
        out.write_bytes(b"original")
        for data in ("{", '{"strings":[{"file":"a","offset":"0x21","original":"a","text":3}]}'):
            self.scene.write_text(data)
            with contextlib.redirect_stderr(io.StringIO()) as errors:
                self.assertEqual(bundle.main(self.args + ["-o", str(out)]), 1)
            self.assertIn("intro.json", errors.getvalue())
            if data != "{":
                self.assertIn("0x21", errors.getvalue())
            self.assertEqual(out.read_bytes(), b"original")

    def test_check_plans_custom_input_without_writing(self):
        sector = bundle.SectorPatch(0, 1, 2, [bundle.Run(0, b"x")])
        with patch.object(patcher, "plan", return_value=[]) as plan, \
                patch.object(bundle, "sector_patches", return_value=[sector]), \
                patch.object(bundle, "track_crcs", return_value=(10, 20)) as crcs, \
                patch.object(patcher, "load_translations", wraps=patcher.load_translations) as load, \
                contextlib.redirect_stdout(io.StringIO()):
            with patch.object(bundle, "write_bundle") as write:
                self.assertEqual(bundle.main(self.args + ["--check"]), 0)
                write.assert_not_called()
            plan.assert_called_once()
            load.assert_called_once_with([self.scene])
            crcs.assert_not_called()
            out = self.root / "My English.tkp"
            self.assertEqual(bundle.main(self.args + ["-o", str(out)]), 0)
            result = bundle.decode(out.read_bytes())
            self.assertEqual(result.translation_id, bundle.translation_id(self.folder))
            self.assertEqual(result.sectors, [sector])
            for original in (self.cue, self.track, self.audio):
                with contextlib.redirect_stderr(io.StringIO()):
                    self.assertEqual(bundle.main(self.args + ["-o", str(original)]), 1)
            self.assertEqual(self.audio.read_bytes(), b"audio")

    def test_no_partial_output(self):
        out = self.root / "output.tkp"
        out.write_bytes(b"old")
        before = set(self.root.iterdir())
        with patch.object(os, "replace", side_effect=OSError("full")), self.assertRaises(OSError):
            bundle.write_bundle(out, b"new", [self.track])
        self.assertEqual(out.read_bytes(), b"old")
        self.assertEqual(set(self.root.iterdir()), before)

    def test_discovery_and_exclusive_options(self):
        with self.assertRaisesRegex(ValueError, "no translation"):
            cli.translation_files(self.root)
        with contextlib.redirect_stderr(io.StringIO()):
            with self.assertRaises(SystemExit):
                cli.main(self.args + ["-t", str(self.scene)])
            with self.assertRaises(SystemExit):
                bundle.main(self.args + ["--check", "-o", "out.tkp"])

    def test_emulator_copy_cannot_follow_link_to_original(self):
        out = self.root / "test"
        out.mkdir()
        os.link(self.audio, out / self.track.name)
        with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
            cli.main(self.args + ["--force", "-o", str(out)])
        self.assertEqual(self.audio.read_bytes(), b"audio")
