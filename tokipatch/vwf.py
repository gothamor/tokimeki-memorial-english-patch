"""Proportional English text: the layout the renderer hook draws, in Python.

The game draws one 16x16 sprite per 2-byte code, `advance` (14) px apart
(game-internals §6a). English is letter-pair encoded (font.PairEncoder,
2 letters per code). In dialogue the hook (renderer.py) doesn't draw each
code's two letters in its own 14 px slot; it lays out the whole run of
English (and any Japanese inside it) proportionally and draws slot k as the
k-th 14 px slice of that line. Every code still takes exactly one slot, so
glyph counts, the typewriter and scrolling are unchanged; the text just
ends earlier in its row of slots.

Rules (this module is the reference; the MIPS in renderer.py must match it):
- A run starts at a letter-pair code and continues through letter pairs and
  Japanese codes 0x8141-0x9872. It ends at the string's end, at 0x8140 (the
  full-width blank, which keeps its own slot, so icons drawn over blank
  cells stay aligned, e.g. the Yes/No lines) and at anything else.
- Each glyph is trimmed to its ink columns. A letter advances ink + 1 px, a
  Japanese glyph ink + 2 px; a space 3 px; the pad byte '#' (odd runs) 0.
- Sprites are 16 px wide, so slice s holds the glyphs that start in its
  14 px; one that ends by its 16th column is drawn whole. One that would
  cross that edge is split: its columns up to sprite column 13, 14 or 15 in
  slice s, the rest in slice s+1. The game draws the sprites of a line from
  last to first, each with a +1,+1 black shadow, so slice s's shadow lands
  on top of slice s+1: the split column is chosen so that no pixel next to
  it has an inked pixel down and to the right of it in slice s+1 (game-
  internals §6f). For the diagonal strokes of K N R X k x & no column
  works; they take a column where one pixel gets shaded, which shows far
  less than moving the glyph 1-2 px (a gap that reads like a space).
- Outside dialogue (menus, labels, the whole UI) the hook draws the same
  monospaced pairs as before: letter 1 at columns 0-4, letter 2 at 7-11.

Proportional text is never wider than pair text, so every existing layout
stays inside its box: a letter is at most 5 + 1 px, so a code's two letters
are at most 12 px, and a moved glyph wastes at most 2 px of a 14 px slice.
"""

from __future__ import annotations

from functools import lru_cache
from typing import Callable, Iterator, List, Optional, Tuple

from . import pairfont

SLICE = 14              # px between sprites (the game's glyph advance)
SPRITE = 16             # sprite width: a glyph may end in columns 14-15
SPACE_ADVANCE = 3
LETTER_GAP = 1
KANJI_GAP = 2
KANJI_BLANK_ADVANCE = 12
PAD = "#"               # zero-width filler for odd runs (not in the font)
FIRST_CHAR, CHAR_COUNT = 0x20, 96
SLICE_BYTES = 0x60      # 12 rows x 16 px, 4 bpp (the game's upload buffer)
BLANK_CODE = 0x8140
KANJI_END = 0x9873      # first code without a glyph (font range table's end)

Rows = Tuple[int, ...]  # 12 rows, bit 11 = leftmost pixel


@lru_cache(maxsize=None)
def letter_rows(index: int) -> Rows:
    """Rows of letter `index` (byte - 0xA0) as the 5-px cell, bit 11 leftmost."""
    ch = pairfont.char(FIRST_CHAR + index)
    rows = pairfont.letter_rows(ch) if pairfont.supported(ch) else [0] * 12
    return tuple(r << 7 for r in rows)


def glyph_rows_from_font(glyph: bytes) -> Rows:
    """Rows of an 18-byte 12x12 1bpp game glyph, bit 11 leftmost."""
    bits = int.from_bytes(glyph, "big")
    return tuple((bits >> (144 - 12 * (y + 1))) & 0xFFF for y in range(12))


@lru_cache(maxsize=4096)
def ink(rows: Rows) -> Tuple[int, int]:
    """(left blank columns, ink width) of a glyph; (0, 0) when blank."""
    m = 0
    for r in rows:
        m |= r
    if not m:
        return 0, 0
    left = 0
    while not m & (0x800 >> left):
        left += 1
    right = 0
    while not m & (1 << right):
        right += 1
    return left, 12 - left - right


Glyph = Tuple[str, int, Rows]   # (kind "letter"/"kanji", letter index or code, rows)


def run_glyphs(data: bytes, start: int,
               kanji: Optional[Callable[[int], Rows]] = None) -> Iterator[Glyph]:
    """The glyphs of the run of proportional text at data[start:].

    `kanji(code)` returns a Japanese glyph's rows (from the game font); when
    it's None, Japanese ends the run (used for width checks without a disc).
    """
    p = start
    while p + 1 < len(data) and data[p] and data[p + 1]:
        hi, lo = data[p], data[p + 1]
        if hi >= 0xA0:
            for b in (hi, lo):
                yield "letter", b - 0xA0, letter_rows(b - 0xA0)
        else:
            code = hi << 8 | lo
            if not BLANK_CODE < code < KANJI_END or kanji is None:
                return
            yield "kanji", code, kanji(code)
        p += 2


def split_column(rows: Rows, left: int, width: int, col: int) -> Optional[int]:
    """Where to split a glyph at sprite column `col` that crosses the sprite's
    edge: the last glyph column drawn in this slice, or None (move it).

    First choice: a column where the slice's shadow shades no ink of the next
    slice; then one where it shades a single pixel (the diagonal letters
    K N R X k x & always have one); only then move the glyph, whose 1-2 px
    gap reads like a space."""
    once = twice = 0        # bit 11 - left - x: ink at (x, y) and (x + 1, y + 1)
    for y in range(11):
        d = rows[y] & (rows[y + 1] << 1)
        twice |= once & d
        once |= d
    for shaded in (once, twice):
        for last in (15, 14, 13):
            gx = last - col
            if 0 <= gx <= width - 2 and not (shaded >> (11 - left - gx)) & 1:
                return gx
    return None


Part = Tuple[int, int, int, Rows, int, int]  # slice, column, left, rows, first, last glyph column


def layout(glyphs) -> List[Part]:
    """Place glyphs: the parts drawn into each slice, for inked glyphs."""
    placed: List[Part] = []
    s, c = 0, 0
    for kind, value, rows in glyphs:
        left, width = ink(rows)
        if not width:
            if kind == "letter":
                c += SPACE_ADVANCE if value == 0 else 0
            else:
                c += KANJI_BLANK_ADVANCE
        else:
            gx = None
            if c + width > SPRITE:
                gx = split_column(rows, left, width, c)
                if gx is None:
                    s, c = s + 1, 0
            if gx is None:
                placed.append((s, c, left, rows, 0, width - 1))
            else:
                placed.append((s, c, left, rows, 0, gx))
                placed.append((s + 1, c - SLICE, left, rows, gx + 1, width - 1))
            c += width + (LETTER_GAP if kind == "letter" else KANJI_GAP)
        while c >= SLICE:
            s, c = s + 1, c - SLICE
    return placed


def _plot(out: bytearray, col: int, left: int, rows: Rows,
          first: int = 0, last: int = 15) -> None:
    """Draw glyph columns first..last (counted from the ink's left edge) with
    the ink's left edge at sprite column `col` (which may be negative)."""
    for y, r in enumerate(rows):
        for gx in range(first, last + 1):
            x = col + gx
            if 0 <= x < 16 and (r << left) & (0x800 >> gx):
                out[y * 8 + x // 2] |= 0x10 if x & 1 else 0x01


def render_run(data: bytes, start: int, slices: int,
               kanji: Optional[Callable[[int], Rows]] = None) -> List[bytes]:
    """The 4bpp sprites (SLICE_BYTES each) the hook draws for `slices` codes
    of the run starting at data[start]."""
    out = [bytearray(SLICE_BYTES) for _ in range(slices)]
    for s, col, left, rows, first, last in layout(run_glyphs(data, start, kanji)):
        if s < slices:
            _plot(out[s], col, left, rows, first, last)
    return [bytes(b) for b in out]


def render_pair(hi: int, lo: int) -> bytes:
    """The monospaced sprite of one letter-pair code (outside dialogue)."""
    out = bytearray(SLICE_BYTES)
    _plot(out, 0, 0, letter_rows(hi - 0xA0))
    _plot(out, 7, 0, letter_rows(lo - 0xA0))
    return bytes(out)


def worst_kanji(code: int) -> Rows:
    """A Japanese glyph whose ink fills the whole 12 px cell (for checks
    without the game font, and for inserted names of unknown text)."""
    return (0xFFF,) * 12


def extent(data: bytes, kanji: Callable[[int], Rows] = worst_kanji) -> int:
    """Where the ink of a dialogue line (its bytes, as layout_string reads
    them) ends, in px from the line's start: proportional runs as the hook
    lays them out, other codes in their own 14 px slot."""
    end, i = 0, 0
    codes = [(data[k], data[k + 1]) for k in range(0, len(data) - 1, 2)]
    while i < len(codes):
        hi, lo = codes[i]
        code = hi << 8 | lo
        if hi >= 0xA0:
            for s, col, left, rows, first, last in layout(run_glyphs(data, 2 * i, kanji)):
                end = max(end, (i + s) * SLICE + col + last + 1)
            j = i
            while j < len(codes) and (codes[j][0] >= 0xA0 or
                                      BLANK_CODE < (codes[j][0] << 8 | codes[j][1]) < KANJI_END):
                j += 1
            i = j
            continue
        if BLANK_CODE < code < KANJI_END:
            w = ink(kanji(code))
            if w[1]:
                end = max(end, i * SLICE + w[0] + w[1])
        i += 1
    return end


def text_width(text: str) -> int:
    """Width in px of English text drawn proportionally from a slice start
    (the end of the last glyph's ink). Japanese isn't measured here."""
    data = bytearray()
    for ch in text:
        data.append(pairfont.code(ch) | 0x80)
    if len(data) % 2:
        data.append(ord(PAD) | 0x80)
    end = 0
    for s, col, left, rows, first, last in layout(run_glyphs(bytes(data), 0)):
        end = max(end, s * SLICE + col + last + 1)
    return end
