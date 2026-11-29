"""Extension segment: room for new data in RAM, loaded from unused sectors.

The game has no free RAM by design (game-internals §9). The census found that
primitive pool A, two 40 KB halves at 0x800E94A0 (one per frame buffer), is
mostly empty: the most any mode used is about 11 KB of a half (the game
club's shooter, state 0x90, where pool A holds the game's own primitives;
everywhere else it is libgs's packet area and stays under 4 KB). Two
instructions in the frame set-up 0x800422C8 compute `base + buffer * 0xA000`;
changing their shift from 13 to 12 makes the stride 0x5000, so both halves
fit in 0x800E94A0-0x800F34A0 (20 KB each), and

    0x800F34A0-0x800FD4A0  (40 KB)  is the segment, never touched by the game.

On disc the segment fills the first sectors of the 150 unused Form 1 sectors
at the end of track 1 (LBA 298350-298499, game-internals §1). Layout:

    +0   magic b"TKX1"
    +4   payload size in words (n)
    +8   sum of the n payload words, mod 2**32
    +12  0
    +16  payload: the string bank, then the renderer's 5x12 font
    ...  zeros up to the last sector's last 4 bytes
    -4   the game's file trailer: big-endian 16-bit byte sum, 12 10

The trailer isn't optional: when the game's read 0x80046318 finishes, its CD
task checks that the buffer's last word ends in 12 10 and otherwise retries
the read forever (0x80045D80; game-internals §4).

Loading: the overlay loader's success path calls the cache flush 0x80042458
(`jal` at 0x80079044, the loader state 0x800B6D34 just set to 3). LOADER_SOURCE
(placed in the EXE by renderer.build) runs instead: if the segment in RAM has
the magic and the right sum it tail-calls the flush; otherwise it starts the
game's read 0x80046318 of the segment's sectors and sets the loader state back
to 1 (reading). The loader polls that read like its own, verifies the overlay
again (unchanged, so it passes) and comes back here, now with a good segment.
So the first overlay load (NAME_ENT.EXN, at the title) loads the segment, and
any later overlay load repairs it if something wrote over it.

The string bank holds dialogue strings that don't fit back into their file
(patcher.apply_dialogue): their pointers are absolute, so a pointer may point
into the bank instead.
"""

from __future__ import annotations

import struct
from typing import Dict, List

from .iso9660 import Entry

ADDR = 0x800F34A0
END = 0x800FD4A0
LBA = 298350
FREE_SECTORS = 150                  # LBA 298350-298499
SECTOR = 2048
DISC_SECTORS = (END - ADDR) // SECTOR   # 20 disc sectors kept for the segment
# The segment's reads stop at 19 sectors (0x800F34A0-0x800FCCA0): the last
# 2 KB below END is RAM no read and nothing in the game writes (§9, §10),
# so the patched game keeps buffers there that must outlive a segment
# reload. A whole-sector read must stay below WRITABLE.
MAX_SECTORS = DISC_SECTORS - 1
WRITABLE = ADDR + MAX_SECTORS * SECTOR  # 0x800FCCA0
# The {G} buffer (the girl's name with its suffix), moved here from
# 0x800CA190 (12 bytes, followed by the banner buffer 0x800CA19C), so
# "Tatebayashi-san" fits and the speaker label 0x800CA188 can use the old
# room (game-internals §6e, §10). translation/character_names.json rewrites
# every address build; tests/test_name_buffer.py checks the list is whole.
G_BUFFER = WRITABLE
G_BUFFER_SIZE = 24
MAGIC = b"TKX1"
HEADER = 16
TRAILER = 4
TRAILER_MARK = bytes([0x12, 0x10])  # what the game's CD task checks for
CAPACITY = MAX_SECTORS * SECTOR - HEADER - TRAILER
PATH = "(extension segment, LBA 298350)"

READ = 0x80046318                   # read(sectors, buffer, lba)
FLUSH = 0x80042458                  # EnterCriticalSection, FlushCache, ExitCriticalSection
LOADER_STATE = 0x800B6D34           # 1 reading, 2 read done, 3 loaded and verified
LOADER_SITE = 0x80079044            # `jal 0x80042458` after an overlay verifies
LOADER_SITE_ORIGINAL = bytes.fromhex("1609010c")
# The frame set-up's pool A base, `0x800E94A0 + buffer * 5 << 13`: in state
# 0x90 (the game's own primitives) and otherwise (libgs's packet area).
STRIDE_SITES = {
    0x8004232C: (bytes.fromhex("40cb1900"), bytes.fromhex("00cb1900")),  # sll t9,t9,13 -> 12
    0x80042354: (bytes.fromhex("404b0900"), bytes.fromhex("004b0900")),  # sll t1,t1,13 -> 12
}

# The loader, in the EXE (renderer.build places it). Symbols: SEGMENT,
# SEG_MAGIC, SEG_WORDS_MAX, SEG_SECTORS, SEG_LBA, READ, FLUSH, LOADER_STATE.
LOADER_SOURCE = """
seg_check:                      ; instead of the flush after an overlay load
    lui   t0, %hi(SEGMENT)
    addiu t0, t0, %lo(SEGMENT)
    lw    t1, 0(t0)
    lui   t2, %hi(SEG_MAGIC)
    addiu t2, t2, %lo(SEG_MAGIC)
    lw    t3, 4(t0)             ; payload words
    bne   t1, t2, seg_load
    lw    t4, 8(t0)             ; (delay) their sum
    beqz  t3, seg_load
    sltiu at, t3, SEG_WORDS_MAX
    beqz  at, seg_load
    addiu t5, t0, 16
    move  t6, zero
seg_sum:
    lw    t7, 0(t5)
    addiu t5, t5, 4
    addiu t3, t3, -1
    bnez  t3, seg_sum
    addu  t6, t6, t7
    bne   t6, t4, seg_load
    nop
    j     FLUSH                 ; good: the flush the loader asked for
    nop
seg_load:                       ; read it; the loader polls the read as its own
    addiu sp, sp, -24
    sw    ra, 16(sp)
    lui   a1, %hi(SEGMENT)
    addiu a1, a1, %lo(SEGMENT)
    addiu a0, zero, SEG_SECTORS
    lui   a2, %hi(SEG_LBA)
    jal   READ
    addiu a2, a2, %lo(SEG_LBA)
    addiu t0, zero, 1
    lw    ra, 16(sp)
    lui   at, %hi(LOADER_STATE)
    sb    t0, %lo(LOADER_STATE)(at)
    jr    ra
    addiu sp, sp, 24
"""


class Segment:
    """The segment's payload, built up by the patcher."""

    def __init__(self):
        self.payload = bytearray()
        self.strings: Dict[bytes, int] = {}
        self.bank_strings = 0
        self.bank_bytes = 0

    def _check(self, extra: int) -> None:
        if len(self.payload) + extra > CAPACITY:
            raise ValueError(f"the extension segment is full ({CAPACITY} bytes)")

    def add(self, blob: bytes, align: int = 4) -> int:
        """Append data; return its RAM address."""
        pad = -len(self.payload) % align
        self._check(pad + len(blob))
        self.payload += bytes(pad)
        at = ADDR + HEADER + len(self.payload)
        self.payload += blob
        return at

    def add_string(self, raw: bytes) -> int:
        """A NUL-terminated string in the bank (identical ones are stored once).

        Word-aligned: the game reads text byte by byte as far as seen, but
        string literals in its own files always start on a 4-byte boundary."""
        if raw not in self.strings:
            self.strings[raw] = self.add(raw + b"\0", align=4)
            self.bank_strings += 1
            self.bank_bytes += len(raw) + 1
        return self.strings[raw]

    def image(self) -> bytes:
        """Header + payload, padded to whole sectors, with the file trailer."""
        body = bytes(self.payload) + bytes(-len(self.payload) % 4)
        words = struct.unpack(f"<{len(body) // 4}I", body)
        head = MAGIC + struct.pack("<III", len(words), sum(words) & 0xFFFFFFFF, 0)
        data = head + body
        data += bytes(-(len(data) + TRAILER) % SECTOR)
        return data + (sum(data) & 0xFFFF).to_bytes(2, "big") + TRAILER_MARK

    def sectors(self) -> int:
        return len(self.image()) // SECTOR


def symbols(sectors: int) -> dict:
    return {"SEGMENT": ADDR, "SEG_MAGIC": struct.unpack("<I", MAGIC)[0],
            "SEG_WORDS_MAX": CAPACITY // 4 + 1, "SEG_SECTORS": sectors, "SEG_LBA": LBA,
            "READ": READ, "FLUSH": FLUSH, "LOADER_STATE": LOADER_STATE}


def entry(size: int) -> Entry:
    """A pseudo file for the segment's sectors (not in the ISO directory)."""
    return Entry(PATH, LBA, size, False)


def patch_exe(exe: bytearray, base: int, loader: int) -> List[str]:
    """Shrink pool A's stride and hook the loader. `loader` = seg_check's address."""
    from . import mips
    for addr, (orig, _) in list(STRIDE_SITES.items()) + [(LOADER_SITE, (LOADER_SITE_ORIGINAL, None))]:
        if bytes(exe[addr - base:addr - base + 4]) != orig:
            raise ValueError(f"SLPM_86.053: {addr:#010x} doesn't hold the expected original code")
    for addr, (_, new) in STRIDE_SITES.items():
        exe[addr - base:addr - base + 4] = new
    exe[LOADER_SITE - base:LOADER_SITE - base + 4] = mips.assemble("jal seg_check", LOADER_SITE,
                                                                   {"seg_check": loader})
    return [f"extension segment: pool A stride 0xA000 -> 0x5000 at "
            + "/".join(f"{a:#010x}" for a in STRIDE_SITES)
            + f"; loader hooked at {LOADER_SITE:#010x}"]
