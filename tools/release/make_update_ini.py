"""Writes update.ini, the manifest the launcher's updater reads.

The launcher checks for updates by downloading

    https://github.com/<repo>/releases/latest/download/update.ini

(GitHub sends the newest *published* release's file), then downloads this
system's package from the same release and checks its size and SHA-256
(docs/releasing.md "Updates", docs/native-app.md "Updates").
.github/workflows/release.yml runs this on the release's packages and
uploads the result with them.

    python tools/release/make_update_ini.py DIR --version X.Y [--tag vX.Y]

reads the packages in DIR (the names in PACKAGES; missing ones are left
out) and writes DIR/update.ini.
"""

import argparse
import hashlib
import os
import re
import sys

# The packages, by the app's platform name (update.jai's UPDATE_PLATFORM).
PACKAGES = {
    "windows-x64": "TokimekiPatcher.exe",
    "macos-arm64": "TokimekiPatcher-macos-arm64.zip",
    "macos-x86_64": "TokimekiPatcher-macos-x86_64.zip",
    "linux-x86_64": "TokimekiPatcher-linux-x86_64.AppImage",
}

MANIFEST_FORMAT = 1
SAFE = re.compile(r"^[A-Za-z0-9_-][A-Za-z0-9._-]*$")


def manifest_text(version, tag, entries):
    """entries: {platform: (file name, size, sha256 hex)}."""
    for value in [version, tag] + [e[0] for e in entries.values()]:
        if not SAFE.match(value):
            raise ValueError(f"unsafe name for the manifest: {value!r}")
    lines = [
        "# Tokimeki Memorial English Patch: what the app's updater installs.",
        f"format={MANIFEST_FORMAT}",
        f"version={version}",
        f"tag={tag}",
    ]
    for platform in PACKAGES:
        if platform in entries:
            name, size, digest = entries[platform]
            lines.append(f"{platform}={name} {size} {digest.lower()}")
    return "\n".join(lines) + "\n"


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("dir")
    ap.add_argument("--version", required=True)
    ap.add_argument("--tag")
    args = ap.parse_args()
    entries = {}
    for platform, name in PACKAGES.items():
        path = os.path.join(args.dir, name)
        if os.path.isfile(path):
            entries[platform] = (name, os.path.getsize(path), sha256_file(path))
    if not entries:
        sys.exit(f"No packages in {args.dir}.")
    text = manifest_text(args.version, args.tag or "v" + args.version, entries)
    out = os.path.join(args.dir, "update.ini")
    with open(out, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    print(f"Wrote {out}:\n{text}", end="")


if __name__ == "__main__":
    main()
