"""Patch bundle (.tkp): the translation as a compact sector-level patch.

    python -m tokipatch.bundle <game.cue> [-o app/data/english.tkp]

The native app (app/, docs/native-app.md) can't run the Python patcher, so
this module runs `patcher.plan()` once against a real disc and records what it
would write: for every Track 1 sector whose user data changes, the CRC32 of
its original and patched 2048 user bytes, and the exact runs of bytes that
differ. Runs are never merged across unchanged bytes, so the bundle holds
only new bytes (English text, the renderer hook, redrawn pixels), never the
game's own data. EDC/ECC isn't stored: the applier regenerates it.

A grown file (relocate.py) is written to new sectors: their entries name
the original sector to start from (`source`), so the moved bytes are copied
from the user's own disc, and the subheader a file's sectors carry.

Format v2, all little-endian:

    header (68 bytes)
      0  4  magic b"TKPB"
      4  2  version (2)
      6  2  flags (0)
      8  8  Track 1 size in bytes
     16  4  CRC32 of the whole original Track 1
     20  4  CRC32 of the whole patched Track 1
     24 32  translation_id: SHA-256 of translation/ (minus extra/) and tokipatch/*.py
                    (minus bundle.py and __main__.py)
     56  4  sector count
     60  4  run count
     64  4  data size
    sector table, sorted by LBA (32 bytes each)
      lba u32, source lba u32, original CRC32 u32, source CRC32 u32,
      patched CRC32 u32, first run u32, run count u16, flags u16,
      subheader 4 bytes
        The patched user data is the source sector's original user data
        (the sector's own when source == lba) with the runs applied.
        original CRC32 is of the sector's own user data before patching,
        source CRC32 of the source's. flags bit 0: source != lba (a copy);
        bit 1: write `subheader` (both copies). A source sector is never
        itself patched.
    run table (8 bytes each)
      offset in user data u16, length u16, offset in data blob u32
    data blob
    trailer: CRC32 of everything above, u32
"""

from __future__ import annotations

import argparse
import hashlib
import os
import struct
import sys
import tempfile
import time
import zlib
from dataclasses import dataclass, field
from pathlib import Path
from typing import Dict, Iterable, List, Optional, Tuple

from . import patcher, relocate
from .cd import DATA_OFFSET, DATA_SIZE, SECTOR_SIZE, Track, is_form1, regenerate_form1

ROOT = Path(__file__).resolve().parent.parent
TRANSLATION_DIR = ROOT / "translation"
PACKAGE_DIR = Path(__file__).resolve().parent
DEFAULT_OUTPUT = ROOT / "app" / "data" / "english.tkp"

MAGIC = b"TKPB"
VERSION = 2
HEADER = struct.Struct("<4sHHQII32sIII")
SECTOR = struct.Struct("<IIIIIIHH4s")
FLAG_COPY, FLAG_SUBHEADER = 1, 2
RUN = struct.Struct("<HHI")
TEXT_SUFFIXES = {".json", ".py", ".txt", ".md"}


@dataclass
class Run:
    offset: int
    data: bytes


@dataclass
class SectorPatch:
    lba: int
    original_crc: int
    patched_crc: int
    runs: List[Run] = field(default_factory=list)
    source: Optional[int] = None         # copy this original sector's user data first
    source_crc: int = 0
    subheader: Optional[bytes] = None    # 4 bytes to write (both copies)


@dataclass
class Bundle:
    track_size: int
    original_crc: int
    patched_crc: int
    translation_id: bytes
    sectors: List[SectorPatch]

    def apply_to_data(self, lba: int, data: bytes, source: Optional[bytes] = None) -> bytes:
        """Patched user data of one sector (for tests and cross-checks);
        `source`: the source sector's original user data, for a copy."""
        for s in self.sectors:
            if s.lba == lba:
                out = bytearray(source if s.source is not None else data)
                for r in s.runs:
                    out[r.offset:r.offset + len(r.data)] = r.data
                return bytes(out)
        return data


def translation_id(translation_dir: Path = TRANSLATION_DIR, package_dir: Path = PACKAGE_DIR) -> bytes:
    """SHA-256 over everything that decides the patch's bytes.

    Text files are hashed with LF line endings so a checkout with
    core.autocrlf gives the same id on every OS.
    """
    h = hashlib.sha256()
    inputs = [p for p in sorted(translation_dir.rglob("*"))
             if p.is_file() and p.suffix.lower() != ".tkp" and p.relative_to(translation_dir).parts[0] != "extra"]
    # bundle.py and __main__.py only package or drive the patch; they
    # don't decide its bytes.
    files = [("translation/" + p.relative_to(translation_dir).as_posix(), p) for p in inputs]
    files += [("tokipatch/" + p.name, p) for p in sorted(package_dir.glob("*.py"))
              if p.name not in ("bundle.py", "__main__.py")]
    for rel, p in files:
        data = p.read_bytes()
        if p.suffix.lower() in TEXT_SUFFIXES:
            data = data.replace(b"\r\n", b"\n")
        rel = p.relative_to(ROOT).as_posix() if ROOT in p.parents else p.name
        h.update(rel.encode("utf-8") + b"\0" + struct.pack("<Q", len(data)) + data)
    return h.digest()


def diff_runs(old: bytes, new: bytes) -> List[Run]:
    """Exact runs of differing bytes (no unchanged byte is ever included)."""
    runs: List[Run] = []
    i, n = 0, len(new)
    while i < n:
        if old[i] == new[i]:
            i += 1
            continue
        start = i
        while i < n and old[i] != new[i]:
            i += 1
        runs.append(Run(start, bytes(new[start:i])))
    return runs


def sector_patches(track: Track, edits: Iterable[patcher.FileEdit]) -> List[SectorPatch]:
    """Turn planned file edits into per-sector byte runs."""
    by_lba: Dict[int, SectorPatch] = {}
    sources = set()
    for edit in edits:
        new = bytes(edit.data)
        if edit.moved_to is not None:
            subs = relocate.subheaders(len(new) // DATA_SIZE)
            for i, sub in enumerate(subs):
                lba = edit.moved_to + i
                if lba in by_lba:
                    raise ValueError(f"LBA {lba} is patched by two files")
                sector = track.read_sector(lba)
                if not is_form1(sector):
                    raise ValueError(f"LBA {lba} (new home of {edit.entry.path}) is not Form 1")
                own = sector[DATA_OFFSET:DATA_OFFSET + DATA_SIZE]
                part = new[i * DATA_SIZE:(i + 1) * DATA_SIZE]
                src = edit.entry.lba + i if i * DATA_SIZE < len(edit.original) else None
                start = own
                if src is not None:
                    start = track.read_sector(src)[DATA_OFFSET:DATA_OFFSET + DATA_SIZE]
                    sources.add(src)
                by_lba[lba] = SectorPatch(lba, zlib.crc32(own), zlib.crc32(part),
                                          diff_runs(start, part), src,
                                          zlib.crc32(start) if src is not None else 0, sub)
            continue
        for pos in range(0, len(new), DATA_SIZE):
            old_part = edit.original[pos:pos + DATA_SIZE]
            new_part = new[pos:pos + DATA_SIZE]
            if old_part == new_part:
                continue
            lba = edit.entry.lba + pos // DATA_SIZE
            if lba in by_lba:
                raise ValueError(f"LBA {lba} is patched by two files")
            sector = track.read_sector(lba)
            if not is_form1(sector):
                raise ValueError(f"LBA {lba} ({edit.entry.path}) is not a Mode 2 Form 1 sector")
            user_old = sector[DATA_OFFSET:DATA_OFFSET + DATA_SIZE]
            # The last sector of a file keeps whatever follows the file.
            user_new = new_part + user_old[len(new_part):]
            by_lba[lba] = SectorPatch(lba, zlib.crc32(user_old), zlib.crc32(user_new),
                                      diff_runs(user_old, user_new))
    clash = sources & set(by_lba)
    if clash:
        raise ValueError(f"LBA {min(clash)} is both copied and patched")
    return [by_lba[k] for k in sorted(by_lba)]


def patched_sector(sector: bytes, patch: SectorPatch, source: Optional[bytes] = None) -> bytes:
    """`source`: the raw source sector as on the original disc, for a copy."""
    out = bytearray(sector)
    if patch.source is not None:
        out[DATA_OFFSET:DATA_OFFSET + DATA_SIZE] = source[DATA_OFFSET:DATA_OFFSET + DATA_SIZE]
    if patch.subheader is not None:
        out[0x10:0x18] = patch.subheader * 2
    for r in patch.runs:
        start = DATA_OFFSET + r.offset
        out[start:start + len(r.data)] = r.data
    regenerate_form1(out)
    return bytes(out)


def track_crcs(path: Path, sectors: List[SectorPatch], chunk_sectors: int = 4096) -> Tuple[int, int]:
    """CRC32 of the whole track as it is, and as it will be once patched."""
    todo = {s.lba: s for s in sectors}
    original = patched = 0
    copies = {}
    with open(path, "rb") as src:
        for s in sectors:
            if s.source is not None:
                src.seek(s.source * SECTOR_SIZE)
                copies[s.lba] = src.read(SECTOR_SIZE)
    with open(path, "rb") as f:
        lba = 0
        while True:
            chunk = f.read(chunk_sectors * SECTOR_SIZE)
            if not chunk:
                break
            original = zlib.crc32(chunk, original)
            hits = [x for x in range(lba, lba + len(chunk) // SECTOR_SIZE) if x in todo]
            if hits:
                buf = bytearray(chunk)
                for x in hits:
                    at = (x - lba) * SECTOR_SIZE
                    buf[at:at + SECTOR_SIZE] = patched_sector(buf[at:at + SECTOR_SIZE], todo[x],
                                                              copies.get(x))
                chunk = bytes(buf)
            patched = zlib.crc32(chunk, patched)
            lba += chunk_sectors
    return original, patched


def encode(bundle: Bundle) -> bytes:
    sector_table = bytearray()
    run_table = bytearray()
    blob = bytearray()
    run_index = 0
    for s in bundle.sectors:
        if len(s.runs) > 0xFFFF:
            raise ValueError(f"LBA {s.lba}: too many runs")
        copy = s.source is not None
        flags = (FLAG_COPY if copy else 0) | (FLAG_SUBHEADER if s.subheader is not None else 0)
        sector_table += SECTOR.pack(s.lba, s.source if copy else s.lba, s.original_crc,
                                    s.source_crc if copy else s.original_crc, s.patched_crc,
                                    run_index, len(s.runs), flags, s.subheader or bytes(4))
        for r in s.runs:
            run_table += RUN.pack(r.offset, len(r.data), len(blob))
            blob += r.data
        run_index += len(s.runs)
    header = HEADER.pack(MAGIC, VERSION, 0, bundle.track_size, bundle.original_crc,
                         bundle.patched_crc, bundle.translation_id,
                         len(bundle.sectors), run_index, len(blob))
    body = header + bytes(sector_table) + bytes(run_table) + bytes(blob)
    return body + struct.pack("<I", zlib.crc32(body))


def decode(raw: bytes) -> Bundle:
    if len(raw) < HEADER.size + 4:
        raise ValueError("bundle is truncated")
    body, (trailer,) = raw[:-4], struct.unpack("<I", raw[-4:])
    if zlib.crc32(body) != trailer:
        raise ValueError("bundle is corrupt (CRC mismatch)")
    (magic, version, header_flags, track_size, original_crc, patched_crc, tid,
     sector_count, run_count, data_size) = HEADER.unpack_from(body, 0)
    if magic != MAGIC:
        raise ValueError("not a .tkp bundle")
    if version != VERSION:
        raise ValueError(f"unsupported bundle version {version}")
    if header_flags:
        raise ValueError("unsupported bundle flags")
    at = HEADER.size
    runs_at = at + sector_count * SECTOR.size
    blob_at = runs_at + run_count * RUN.size
    if blob_at + data_size != len(body):
        raise ValueError("bundle sizes don't add up")
    runs = []
    for i in range(run_count):
        offset, length, data_off = RUN.unpack_from(body, runs_at + i * RUN.size)
        if offset + length > DATA_SIZE or data_off + length > data_size:
            raise ValueError(f"run {i} is out of range")
        runs.append(Run(offset, body[blob_at + data_off:blob_at + data_off + length]))
    sectors = []
    for i in range(sector_count):
        lba, src, ocrc, scrc, pcrc, first, count, flags, sub = SECTOR.unpack_from(body, at + i * SECTOR.size)
        if first + count > run_count:
            raise ValueError(f"sector {i} refers past the run table")
        copy = bool(flags & FLAG_COPY)
        if flags & ~(FLAG_COPY | FLAG_SUBHEADER) or copy != (src != lba):
            raise ValueError(f"sector {i} has invalid flags")
        sectors.append(SectorPatch(lba, ocrc, pcrc, runs[first:first + count],
                                   src if copy else None, scrc if copy else 0,
                                   sub if flags & FLAG_SUBHEADER else None))
    return Bundle(track_size, original_crc, patched_crc, tid, sectors)


def _plan(cue_or_bin: Path, translations: List[Path], log):
    from .__main__ import parse_cue

    src = cue_or_bin.resolve()
    data_path = src
    originals = [src]
    if src.suffix.lower() == ".cue":
        names, data_name = parse_cue(src)
        if data_name is None:
            raise ValueError("no MODE2/2352 data track in the .cue")
        originals.extend(src.parent / name for name in names)
        data_path = src.parent / data_name
    patches = patcher.load_translations(translations)
    with Track(data_path) as track:
        edits = patcher.plan(track, *patches, log=log)
        sectors = sector_patches(track, edits)
    if not sectors:
        raise ValueError("the translation makes no changes")
    return data_path, originals, sectors


def build(cue_or_bin: Path, translations: List[Path], log=print) -> Bundle:
    data_path, _, sectors = _plan(cue_or_bin, translations, log)
    return _finish(data_path, sectors, translations[0].parent, log)


def _finish(data_path, sectors, folder, log):
    log(f"  {len(sectors)} sector(s) change; computing whole-track CRCs")
    original_crc, patched_crc = track_crcs(data_path, sectors)
    return Bundle(data_path.stat().st_size, original_crc, patched_crc, translation_id(folder), sectors)


def write_bundle(output: Path, raw: bytes, originals: List[Path]) -> None:
    if output.is_symlink() or any(output.resolve() == src.resolve() or
                                  (output.exists() and src.exists() and output.samefile(src))
                                  for src in originals):
        raise ValueError(f"unsafe destination: {output} could overwrite an original file")
    output.parent.mkdir(parents=True, exist_ok=True)
    tmp = tempfile.NamedTemporaryFile(dir=output.parent, delete=False)
    try:
        with tmp:
            tmp.write(raw)
        os.replace(tmp.name, output)
    finally:
        Path(tmp.name).unlink(missing_ok=True)


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(prog="python -m tokipatch.bundle",
                                 description="Write the translation as a .tkp patch bundle for the native app.")
    ap.add_argument("input", type=Path, help="the original game's .cue (or its Track 1 .bin)")
    ap.add_argument("--translation-dir", type=Path, default=TRANSLATION_DIR,
                    help="complete translation folder, including graphics (default: translation/)")
    mode = ap.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true", help="validate against the disc without writing a bundle")
    mode.add_argument("-o", "--output", type=Path, default=DEFAULT_OUTPUT,
                    help=f"bundle to write (default: {DEFAULT_OUTPUT.relative_to(ROOT).as_posix()})")
    args = ap.parse_args(argv)
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(errors="backslashreplace")
    started = time.monotonic()
    try:
        from .__main__ import translation_files
        files = translation_files(args.translation_dir)
        data, originals, sectors = _plan(args.input, files, print)
        if args.check:
            print(f"Translation OK: {len(files)} files, {len(sectors)} changed sectors. Nothing written.")
            return 0
        bundle = _finish(data, sectors, args.translation_dir, print)
        raw = encode(bundle)
        write_bundle(args.output, raw, originals)
    except (ValueError, OSError) as e:
        print(f"error: {e}", file=sys.stderr)
        return 1
    runs = sum(len(s.runs) for s in bundle.sectors)
    new_bytes = sum(len(r.data) for s in bundle.sectors for r in s.runs)
    print(f"Wrote {args.output} ({len(raw):,} bytes): {len(bundle.sectors)} sectors, {runs} runs, "
          f"{new_bytes:,} new bytes; track CRC32 {bundle.original_crc:08x} -> {bundle.patched_crc:08x}; "
          f"translation {bundle.translation_id.hex()[:12]} ({time.monotonic() - started:.1f}s)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
