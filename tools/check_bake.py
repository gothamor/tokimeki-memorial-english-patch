"""Check the launcher's asset cache in a disposable source tree.

Run python3 tools/check_bake.py /path/to/jai-linux with glslc on PATH.
No disc or display is needed. The checks also work with jai.exe and jai-macos.
"""

import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def check(work, compiler):
    for tree in ("app", "native"):
        shutil.copytree(ROOT / tree, work / tree,
                        ignore=shutil.ignore_patterns(".build", "build", "tests"))

    def bake():
        start = time.monotonic()
        subprocess.run([compiler, "app/build.jai", "-", "assets"], cwd=work, check=True)
        print(f"Bake took {time.monotonic() - start:.2f}s", flush=True)
        return {p: p.stat().st_mtime_ns for p in work.glob("*/.build/gen/*")
                if p.is_file() and p.suffix != ".stamp"}

    cold = bake()
    atlas = work / "app/.build/gen/fonts.tkfa"
    icons = [p for p in cold if p.suffix in (".ico", ".png", ".icns")]
    assert atlas in cold and icons
    expected = {p: p.read_bytes() for p in cold}
    assert all(expected.values())
    assert bake() == cold, "A warm build rewrote an asset"

    # Missing output and same-size corruption must both invalidate a hit.
    icons[0].unlink()
    atlas.write_bytes(bytes(len(expected[atlas])))
    repaired = bake()
    assert {p: p.read_bytes() for p in repaired} == expected
    assert all(repaired[p] == cold[p] for p in cold if p not in icons and p != atlas)

    if sys.platform != "darwin":
        shader = work / "native/src/render/beam.hlsl"
        shader.write_bytes(shader.read_bytes() + b"\n// change dependency\n")
        changed = bake()
        rebuilt = {p.stem for p in changed if changed[p] != repaired[p]}
        assert rebuilt == {"beam_vs", "beam_ps"}, rebuilt
        assert bake() == changed
    print("Asset cache checks passed")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="bake check ") as folder:
        check(Path(folder), shutil.which(sys.argv[1]) or sys.argv[1])
