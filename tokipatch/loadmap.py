"""Where the game's code loads each disc file from (static).

The game never looks files up in the ISO 9660 directory: every load is a
call to `read(a0 = sector count, a1 = buffer, a2 = LBA)` (0x80046318,
game-internals §4) with the numbers built into the code, almost always
right before the call:

    lui   a1, 0x8019 ; ori a1, a1, 0x8000      buffer
    addiu a0, zero, 6                           sectors
    jal   read
    ori   a2, zero, 0xAE25                      LBA (delay slot)

`scan()` finds every call in the EXE and the overlays and follows a0, a1
and a2 back to the instructions that set them, within the call's own run of
code (it stops at an earlier call, jump or branch, and at an instruction
something else branches to). A file's LBA can also sit in a table (a data
word) or in an immediate that doesn't reach a read directly; those are
reported apart, since a relocation must account for every one of them.

Only constants that are a file's *first* sector are collected outside read
calls; a read call is mapped to any file its LBA falls in.
"""

from __future__ import annotations

import struct
from dataclasses import dataclass, field
from typing import Dict, Iterable, List, Optional, Tuple

READ = 0x80046318
CHECKSUM = 0x8004636C
EXE_BASE = 0x80041000           # file offset 0x800 (the PS-X EXE header)
OVERLAY_BASE = 0x80132000

ADDIU, ORI, LUI, JAL, J = 0x09, 0x0D, 0x0F, 0x03, 0x02
A0, A1, A2 = 4, 5, 6


@dataclass
class Setter:
    """The instruction(s) that put a constant in an argument register."""
    value: int
    at: int                      # address of the ori/addiu (the low half)
    kind: str                    # "ori", "addiu" (rt = zero + imm) or "lui" (pair)
    lui: Optional[int] = None    # address of the lui, for "lui"


@dataclass
class ReadSite:
    code: str                    # file the call is in (e.g. "SLPM_86.053")
    call: int                    # address of the jal
    count: Optional[Setter]
    buffer: Optional[Setter]
    lba: Optional[Setter]


@dataclass
class Constant:
    """A file's first LBA found outside a read call's arguments."""
    code: str
    at: int
    kind: str                    # "word" (aligned data word) or "ori"/"addiu"/"lui"


@dataclass
class CodeFile:
    name: str
    data: bytes                  # the code/data as loaded (no EXE header)
    base: int

    @property
    def words(self) -> Tuple[int, ...]:
        return struct.unpack("<%dI" % (len(self.data) // 4), self.data[:len(self.data) // 4 * 4])


@dataclass
class LoadMap:
    reads: List[ReadSite] = field(default_factory=list)
    constants: Dict[int, List[Constant]] = field(default_factory=dict)   # lba -> outside reads

    def sites(self, lba: int, sectors: int) -> List[ReadSite]:
        """Read calls whose LBA falls in [lba, lba + sectors)."""
        return [r for r in self.reads if r.lba and lba <= r.lba.value < lba + sectors]

    def unresolved(self) -> List[ReadSite]:
        return [r for r in self.reads if r.lba is None]


def _sx(v: int) -> int:
    return v - 0x10000 if v & 0x8000 else v


def _branch_target(w: int, addr: int) -> Optional[int]:
    op = w >> 26
    if op in (0x04, 0x05, 0x06, 0x07) or (op == 0x01 and ((w >> 16) & 0x1F) in (0, 1, 0x10, 0x11)):
        return addr + 4 + (_sx(w & 0xFFFF) << 2)
    return None


def _targets(words, base: int) -> set:
    out = set()
    for i, w in enumerate(words):
        t = _branch_target(w, base + 4 * i)
        if t is not None:
            out.add(t)
        if w >> 26 in (J, JAL):
            out.add((base & 0xF0000000) | ((w & 0x3FFFFFF) << 2))
    return out


def _writes(w: int) -> Optional[int]:
    """The register an instruction writes (None for stores, branches, ...)."""
    op = w >> 26
    if op == 0:
        funct = w & 0x3F
        if funct in (0x08, 0x0C, 0x0D, 0x18, 0x19, 0x1A, 0x1B, 0x11, 0x13):
            return None
        if funct == 0x09:                       # jalr
            return (w >> 11) & 0x1F
        return (w >> 11) & 0x1F
    if op == JAL:
        return 31
    if op in (0x08, 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F) or 0x20 <= op <= 0x26:
        return (w >> 16) & 0x1F
    if op == 0x10:                              # mfc0
        return (w >> 16) & 0x1F if ((w >> 21) & 0x1F) == 0 else None
    if op == 0x12:
        return (w >> 16) & 0x1F if ((w >> 21) & 0x1F) in (0, 2) else None
    return None


def _ends_block(w: int) -> bool:
    op = w >> 26
    return (op in (J, JAL) or (op == 0 and (w & 0x3F) in (0x08, 0x09))
            or _branch_target(w, 0) is not None)


def _setter(words, base: int, i: int, reg: int, targets: frozenset = frozenset()) -> Optional[Setter]:
    """Value of `reg` as set by the instruction at index i (ori/addiu from
    zero, or the low half of a lui pair found further back)."""
    w = words[i]
    op, rs, imm = w >> 26, (w >> 21) & 0x1F, w & 0xFFFF
    addr = base + 4 * i
    if op == ORI and rs == 0:
        return Setter(imm, addr, "ori")
    if op == ADDIU and rs == 0:
        return Setter(_sx(imm) & 0xFFFFFFFF, addr, "addiu")
    if op == LUI:
        return Setter(imm << 16, addr, "lui", addr)
    if op in (ORI, ADDIU) and rs == reg:
        for j in range(i - 1, max(i - 16, -1), -1):
            if base + 4 * (j + 1) in targets:
                return None                     # another path joins between the halves
            x = words[j]
            if x >> 26 == LUI and (x >> 16) & 0x1F == reg:
                hi = (x & 0xFFFF) << 16
                lo = imm if op == ORI else _sx(imm)
                return Setter((hi + lo) & 0xFFFFFFFF, addr, "lui", base + 4 * j)
            if _writes(x) == reg or _ends_block(x):
                return None
    return None


def _resolve(words, base: int, i: int, targets: set) -> Dict[int, Optional[Setter]]:
    """a0, a1, a2 of the jal at index i: the delay slot first, then back."""
    out: Dict[int, Optional[Setter]] = {}
    slot = words[i + 1] if i + 1 < len(words) else 0
    r = _writes(slot)
    if r in (A0, A1, A2):
        out[r] = _setter(words, base, i + 1, r, targets)
    j = i - 1
    while j >= 0 and len(out) < 3:
        if base + 4 * (j + 1) in targets:
            break                               # another path joins after j
        w = words[j]
        # j itself ends a block, or is the delay slot of one (an earlier
        # call's delay slot sets that call's arguments, not ours).
        if _ends_block(w) or (j > 0 and _ends_block(words[j - 1])):
            break
        r = _writes(w)
        if r in (A0, A1, A2) and r not in out:
            out[r] = _setter(words, base, j, r, targets)
        j -= 1
    return out


def code_files(exe: bytes, overlays: Dict[str, bytes]) -> List[CodeFile]:
    out = [CodeFile("SLPM_86.053", exe[0x800:], EXE_BASE)]
    out += [CodeFile(name, data, OVERLAY_BASE) for name, data in sorted(overlays.items())]
    return out


def scan(codes: Iterable[CodeFile], starts: Iterable[int]) -> LoadMap:
    """Every read call in `codes`, and every other constant equal to one of
    the files' first LBAs (`starts`)."""
    starts = {s for s in starts if s > 1000}    # small numbers are everywhere
    m = LoadMap()
    used = set()
    for code in codes:
        words = code.words
        targets = _targets(words, code.base)
        for i, w in enumerate(words):
            if w >> 26 == JAL and ((w & 0x3FFFFFF) << 2 | 0x80000000) == READ:
                regs = _resolve(words, code.base, i, targets)
                site = ReadSite(code.name, code.base + 4 * i, regs.get(A0), regs.get(A1), regs.get(A2))
                m.reads.append(site)
                for s in (site.count, site.lba):
                    if s:
                        used.add((code.name, s.at))
        for i, w in enumerate(words):
            addr = code.base + 4 * i
            if w in starts:
                m.constants.setdefault(w, []).append(Constant(code.name, addr, "word"))
            op, rs = w >> 26, (w >> 21) & 0x1F
            s = None
            if op in (ORI, ADDIU) and rs == 0:
                s = _setter(words, code.base, i, (w >> 16) & 0x1F, targets)
            elif op in (ORI, ADDIU) and rs == (w >> 16) & 0x1F:
                s = _setter(words, code.base, i, rs, targets)
            if s and s.value in starts and (code.name, addr) not in used:
                m.constants.setdefault(s.value, []).append(Constant(code.name, addr, s.kind))
    return m
