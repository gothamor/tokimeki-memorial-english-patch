"""The scene catalog (tools/emu/scenes.json) is well-formed."""

import json
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools" / "emu"))


class SceneCatalogTest(unittest.TestCase):
    def test_catalog(self):
        doc = json.loads((ROOT / "tools" / "emu" / "scenes.json").read_text(encoding="utf-8"))
        names = set()
        translations = {p.name for p in (ROOT / "translation").glob("*.json")}
        for s in doc["scenes"]:
            self.assertNotIn(s["name"], names, s["name"])
            names.add(s["name"])
            self.assertTrue(s["what"], s["name"])
            if s.get("tool"):
                self.assertTrue((ROOT / "tools" / "emu" / s["tool"].split()[0]).is_file(), s["tool"])
            for f in s.get("covers", []):
                self.assertIn(f, translations, f"{s['name']}: {f}")
            self.assertGreater(s.get("presses", 30), 0)

    def test_keys(self):
        import scene
        seq = scene.keys({"name": "x", "presses": 3, "key": "Up", "keylist": "C;;Down+C", "wait": 100}, shots=True)
        self.assertEqual(seq, "C,wait:10000,shot:x_01,C,wait:100,shot:x_02,Up,wait:100,"
                              "shot:x_03,Down,wait:600,C,wait:100")


if __name__ == "__main__":
    unittest.main()
