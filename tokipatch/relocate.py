"""Growing a file: give it more sectors somewhere free on the disc.

Files sit back to back on the disc, so a file that needs more room is
moved to free sectors and every reference to it is rewritten (loadmap.py):
the LBA at every read call that loads it (whole or from a later sector),
and the sector count at the calls that load all of it. The game never looks
at the ISO 9660 directory, but our walker and other tools do, so the file's
directory record gets the new extent and size too. The old sectors are left
as they were (nothing reads them any more).

Where it goes (game-internals §1, §12):
  - the extents of EVENT.EXN, GYOZI.EXN and O.BIN, 96 sectors each, which
    nothing loads (§3; checked again here: no read call or constant reaches
    any of their sectors). Below LBA 65536, so a single `ori a2, zero, LBA`
    still reaches them; most loads are built that way.
  - after the extension segment, to the end of track 1 (LBA 298370 on),
    only for files every reference to which holds 32 bits (a `lui` pair or
    a data word).

What it refuses:
  - a reference it can't rewrite: an `addiu` LBA past 0x7FFF, a read call
    loading the file whose count isn't a constant;
  - a constant equal to one of the file's sectors that isn't a read call's
    argument (a table, or something unrelated that happens to be equal),
    unless the grow entry lists it in "refs" (each one checked by hand);
  - growing past what the RAM after the file can hold: in each code file
    that loads it, another read must already load at least that much at the
    same buffer (that memory is the mode's file buffer), unless the entry
    gives "room" (the evidence, e.g. a canary run, documented in
    game-internals);
  - a file whose last 4 bytes aren't the `12 10` trailer (read() retries
    forever without it, §4).
Every grow needs the same on-screen checks as any other change.
"""

from __future__ import annotations

import struct
import zlib
from dataclasses import dataclass, field
from typing import Callable, Dict, List, Optional, Tuple

from . import loadmap, segment
from .cd import DATA_SIZE

POOL = ("CDROM/EXEDIR/EVENT.EXN", "CDROM/EXEDIR/GYOZI.EXN", "CDROM/EXEDIR/O.BIN")
HIGH_START = segment.LBA + segment.DISC_SECTORS
# Data words that equal a sector number but aren't one, checked by hand.
NOT_LBAS = {
    ("BUNKAKEN.EXN", 0x80155E08): "text: 81 96 00 00, the full-width * and its NUL",
    ("BUNKASAI.EXN", 0x80160468): "text: 81 96 00 00 (the same string table as BUNKAKEN)",
}
SUBHEADER_DATA = bytes([0, 0, 0x08, 0])
SUBHEADER_LAST = bytes([0, 0, 0x89, 0])     # end of record, end of file


@dataclass
class GrowPatch:
    file: str
    sectors: int
    source: str
    refs: List[str] = field(default_factory=list)   # "CODE:0xADDR" extra constants to rewrite
    room: str = ""


@dataclass
class Move:
    path: str
    old_lba: int
    old_sectors: int
    new_lba: int
    sectors: int
    notes: List[str] = field(default_factory=list)


def _sx(v: int) -> int:
    return v - 0x10000 if v & 0x8000 else v


def _word(data, off: int) -> int:
    return struct.unpack_from("<I", data, off)[0]


def _put(data: bytearray, off: int, w: int) -> None:
    struct.pack_into("<I", data, off, w)


class Mover:
    """Plans grows against the original disc (plan() owns the edits)."""

    def __init__(self, files, original: Callable[[str], bytes], edit_for, high_end: int):
        self.files = files
        self.original = original
        self.edit_for = edit_for
        self.high_end = high_end
        self.moves: List[Move] = []
        self._map: Optional[loadmap.LoadMap] = None
        self._codes: Dict[str, loadmap.CodeFile] = {}
        self.free: List[List[int]] = []          # [lba, end, encodable in 16 bits]
        for path in POOL:
            e = files[path]
            self.free.append([e.lba, e.lba + e.size // DATA_SIZE, True])
        self.free.append([HIGH_START, high_end, False])

    # -- the static map -------------------------------------------------
    def code_path(self, name: str) -> str:
        return name if name == "SLPM_86.053" else f"CDROM/EXEDIR/{name}"

    def _scan(self, starts) -> loadmap.LoadMap:
        if not self._codes:
            exe = self.original("SLPM_86.053")
            overlays = {p.rsplit("/", 1)[1]: self.original(p) for p in self.files
                        if p.startswith("CDROM/EXEDIR/") and p.endswith(".EXN") and p not in POOL}
            self._codes = {c.name: c for c in loadmap.code_files(exe, overlays)}
        return loadmap.scan(self._codes.values(), starts)

    def _check_pool(self) -> None:
        if self._map is not None:
            return
        lbas = set()
        for path in POOL:
            e = self.files[path]
            lbas |= set(range(e.lba, e.lba + e.size // DATA_SIZE))
        m = self._scan(lbas)
        hits = [r for r in m.reads if r.lba and r.lba.value in lbas]
        hits += [c for v in m.constants.values() for c in v if (c.code, c.at) not in NOT_LBAS]
        if hits:
            raise ValueError(f"the free sectors of {', '.join(POOL)} are referenced by code "
                             f"({hits[0]}); is this the PlayStation the Best disc?")
        self._map = m

    # -- allocation -------------------------------------------------------
    def _alloc(self, sectors: int, limit16: bool, path: str) -> int:
        for span in self.free:
            lba, end, low = span
            if limit16 and not low:
                continue
            if end - lba >= sectors and (not limit16 or lba + sectors - 1 <= 0xFFFF):
                span[0] += sectors
                return lba
        raise ValueError(f"{path}: no free run of {sectors} sector(s) on the disc"
                         + (" below LBA 65536" if limit16 else ""))

    # -- the grow ---------------------------------------------------------
    def grow(self, g: GrowPatch) -> Move:
        self._check_pool()
        where = f"{g.source}: {g.file}"
        entry = self.files.get(g.file)
        if entry is None or entry.is_dir:
            raise ValueError(f"{where}: no such file on the disc")
        if g.file in POOL or any(m.path == g.file for m in self.moves):
            raise ValueError(f"{where}: can't be grown here")
        old_n = (entry.size + DATA_SIZE - 1) // DATA_SIZE
        if entry.size != old_n * DATA_SIZE:
            raise ValueError(f"{where}: not a whole number of sectors")
        if not old_n < g.sectors <= 255:
            raise ValueError(f"{where}: sectors must be more than the file's {old_n} (and at most 255)")
        edit = self.edit_for(g.file, g.source)
        if bytes(edit.original[-2:]) != b"\x12\x10":
            raise ValueError(f"{where}: the file doesn't end in the 12 10 trailer read() needs")

        m = self._scan(set(range(entry.lba, entry.lba + old_n)))
        sites = m.sites(entry.lba, old_n)
        extra = [c for v in m.constants.values() for c in v if (c.code, c.at) not in NOT_LBAS]
        listed = {r.upper() for r in g.refs}
        unknown = [c for c in extra if f"{c.code}:{c.at:#x}".upper() not in listed]
        if unknown:
            shown = ", ".join(f"{c.code}:{c.at:#x} ({c.kind})" for c in unknown)
            raise ValueError(f"{where}: its LBA also appears outside read calls: {shown}. "
                             f"Check each one; list the real references in \"refs\"")
        missing = listed - {f"{c.code}:{c.at:#x}".upper() for c in extra}
        if missing:
            raise ValueError(f"{where}: \"refs\" lists {sorted(missing)}, which isn't one")
        if not sites:
            raise ValueError(f"{where}: no read call loads it (tools/lba_map.py)")
        wide = all(s.lba.kind == "lui" for s in sites) and all(c.kind in ("lui", "word") for c in extra)

        # RAM: the memory after the file must already be a file buffer.
        new_size = g.sectors * DATA_SIZE
        notes = []
        for s in sites:
            if s.lba.value != entry.lba:
                continue
            if s.count is None:
                raise ValueError(f"{where}: the read at {s.code}:{s.call:#x} has no constant count")
            if s.buffer is None:
                raise ValueError(f"{where}: the read at {s.code}:{s.call:#x} has no constant buffer")
            if g.room:
                continue
            b = s.buffer.value
            cover = [r for r in m.reads
                     if r.code == s.code and r is not s and r.buffer and r.count and r.buffer.value <= b
                     and r.buffer.value + r.count.value * DATA_SIZE >= b + new_size]
            if not cover:
                raise ValueError(f"{where}: {s.code} loads it at {b:#x}, and no other read there "
                                 f"loads {new_size} bytes or more over that address; give the "
                                 f"evidence for the room in \"room\"")
            notes.append(f"{s.code}: {b:#x}+{new_size:#x} is covered by its read at {cover[0].call:#x}")
        if g.room:
            notes.append(f"room: {g.room}")

        new_lba = self._alloc(g.sectors, not wide, g.file)
        mv = Move(g.file, entry.lba, old_n, new_lba, g.sectors, notes)
        self._rewrite(mv, sites, extra, where)
        # The data: same bytes, the trailer moved to the new end.
        trailer = bytes(edit.data[-4:])
        edit.data[-4:] = b"\0\0\0\0"
        edit.data.extend(bytes(new_size - len(edit.data)))
        edit.data[-4:] = trailer
        edit.moved_to = new_lba
        edit.free_tail = (entry.size - 4, new_size - 4)
        edit.log.append(f"grown from {old_n} to {g.sectors} sector(s), moved from LBA "
                        f"{entry.lba} to {new_lba}")
        for n in notes:
            edit.log.append(f"    {n}")
        self.moves.append(mv)
        return mv

    def _rewrite(self, mv: Move, sites, extra, where: str) -> None:
        delta = mv.new_lba - mv.old_lba

        def code_edit(name: str):
            return self.edit_for(self.code_path(name), where)

        def set_value(name: str, s: loadmap.Setter, value: int, what: str) -> None:
            ed = code_edit(name)
            base = self._codes[name].base
            off = s.at - base + (0x800 if name == "SLPM_86.053" else 0)
            w = _word(ed.data, off)
            if w != _word(ed.original, off):
                raise ValueError(f"{where}: {name}:{s.at:#x} ({what}) was already patched")
            if s.kind == "ori":
                if value > 0xFFFF:
                    raise ValueError(f"{where}: {name}:{s.at:#x} holds 16 bits, not {value}")
                _put(ed.data, off, (w & 0xFFFF0000) | value)
            elif s.kind == "addiu":
                if value > 0x7FFF:
                    raise ValueError(f"{where}: {name}:{s.at:#x} holds 15 bits, not {value}")
                _put(ed.data, off, (w & 0xFFFF0000) | value)
            else:
                hi_off = s.lui - base + (0x800 if name == "SLPM_86.053" else 0)
                lw = _word(ed.data, hi_off)
                lo_op = w >> 26
                lo = value & 0xFFFF
                hi = (value >> 16) + (1 if lo_op == loadmap.ADDIU and lo & 0x8000 else 0)
                _put(ed.data, hi_off, (lw & 0xFFFF0000) | (hi & 0xFFFF))
                _put(ed.data, off, (w & 0xFFFF0000) | lo)
            ed.log.append(f"{s.at:#x}: {what} -> {value}")

        for s in sites:
            set_value(s.code, s.lba, s.lba.value + delta, f"{mv.path} LBA")
            if s.lba.value == mv.old_lba and s.count.value == mv.old_sectors:
                set_value(s.code, s.count, mv.sectors, f"{mv.path} sectors")
        for c in extra:
            name = c.code
            ed = code_edit(name)
            base = self._codes[name].base
            off = c.at - base + (0x800 if name == "SLPM_86.053" else 0)
            if c.kind == "word":
                old = _word(ed.original, off)
                if _word(ed.data, off) != old:
                    raise ValueError(f"{where}: {name}:{c.at:#x} was already patched")
                _put(ed.data, off, old + delta)
                ed.log.append(f"{c.at:#x}: {mv.path} LBA word -> {old + delta}")
            else:
                s = loadmap._setter(self._codes[name].words, base, (c.at - base) // 4,
                                    (_word(ed.original, off) >> 16) & 0x1F)
                set_value(name, s, s.value + delta, f"{mv.path} LBA")


def find_record(read_file, files, path: str) -> Tuple[str, int]:
    """(directory path, offset in the directory's bytes) of `path`'s record."""
    parent, name = path.rsplit("/", 1) if "/" in path else ("", path)
    if not parent:
        raise ValueError(f"{path}: files in the root directory aren't supported")
    d = files[parent]
    buf = read_file(parent)
    i = 0
    while i < len(buf):
        length = buf[i]
        if length == 0:
            i = (i // DATA_SIZE + 1) * DATA_SIZE
            continue
        rec = buf[i:i + length]
        n = rec[32]
        if rec[33:33 + n].decode("ascii", "replace").split(";")[0].upper() == name:
            if struct.unpack_from("<I", rec, 2)[0] != files[path].lba:
                raise ValueError(f"{path}: its directory record doesn't match")
            return parent, i
        i += length
    raise ValueError(f"{path}: no directory record in {parent} ({d.lba})")


def set_record(data: bytearray, at: int, lba: int, size: int) -> None:
    struct.pack_into("<I", data, at + 2, lba)
    struct.pack_into(">I", data, at + 6, lba)
    struct.pack_into("<I", data, at + 10, size)
    struct.pack_into(">I", data, at + 14, size)


def subheaders(sectors: int) -> List[bytes]:
    return [SUBHEADER_LAST if i == sectors - 1 else SUBHEADER_DATA for i in range(sectors)]


def crc(data: bytes) -> int:
    return zlib.crc32(data)
