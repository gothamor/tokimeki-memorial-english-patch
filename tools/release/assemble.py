"""Verify all runner artifacts and stage the six release assets and notes."""

import argparse
from pathlib import Path
import shutil

from make_update_ini import PACKAGES, manifest_text, sha256_file


def assemble(version, artifacts, stage, github):
    tag = "v" + version
    dist = stage / "dist"
    dist.mkdir(parents=True)
    entries = {}
    checksums = []
    for platform, name in PACKAGES.items():
        source = artifacts / f"TokimekiPatcher-{version}-{platform}"
        package = dist / name
        shutil.copyfile(source / name, package)
        size = package.stat().st_size
        digest = sha256_file(package)
        checksum = f"{digest}  {name}"
        if not size or (source / "SHA256SUMS.txt").read_text(encoding="ascii").strip() != checksum:
            raise ValueError(f"Empty package or incorrect checksum for {name}")
        entries[platform] = (name, size, digest)
        checksums.append(checksum)
        print(f"Verified {name} ({size} bytes)")

    sums = "\n".join(sorted(checksums, key=lambda line: line.split()[1])) + "\n"
    (dist / "SHA256SUMS.txt").write_text(sums, encoding="ascii")
    (dist / "update.ini").write_text(manifest_text(version, tag, entries), encoding="utf-8")

    notes = github / "release-notes" / f"{tag}.md"
    if not notes.is_file():
        notes = github / "release-notes.md"
    body = notes.read_text(encoding="utf-8").replace("{{VERSION}}", version)
    body += f"\n### SHA-256\n\n```\n{sums}```\n"
    (stage / "notes.md").write_text(body, encoding="utf-8")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("version")
    args = parser.parse_args()
    assemble(args.version, Path("artifacts"), Path("stage"), Path(".github"))
