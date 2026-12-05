"""tools/release/make_update_ini.py: the manifest the launcher's updater
reads (the app's side is app/tests/update_test.jai)."""

import hashlib
import os
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools", "release"))
import make_update_ini as mu  # noqa: E402


class ManifestTest(unittest.TestCase):
    def test_from_packages(self):
        with tempfile.TemporaryDirectory() as d:
            data = b"not really an exe"
            with open(os.path.join(d, "TokimekiPatcher.exe"), "wb") as f:
                f.write(data)
            subprocess.run([sys.executable, os.path.join(ROOT, "tools", "release", "make_update_ini.py"),
                            d, "--version", "1.2"], check=True, capture_output=True)
            with open(os.path.join(d, "update.ini"), "rb") as f:
                text = f.read().decode("utf-8")
        self.assertNotIn("\r", text)
        self.assertIn("format=1\n", text)
        self.assertIn("version=1.2\ntag=v1.2\n", text)
        self.assertIn(f"windows-x64=TokimekiPatcher.exe {len(data)} {hashlib.sha256(data).hexdigest()}\n", text)
        self.assertNotIn("linux-x86_64=", text)

    def test_unsafe_names_refused(self):
        for name in ["../evil.exe", "a b", ".hidden", "a/b"]:
            with self.assertRaises(ValueError):
                mu.manifest_text("1.2", "v1.2", {"windows-x64": (name, 1, "ab" * 32)})


if __name__ == "__main__":
    unittest.main()
