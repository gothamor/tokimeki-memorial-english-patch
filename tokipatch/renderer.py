"""Renderer hook: draws English on the fly, proportionally in dialogue.

The game's text path (docs/game-internals.md §6a) is add_text (0x8004E788)
-> layout_string (0x8004F268) -> render_glyph(index) (0x8004F364), which has
the glyph expander (0x8004F4F0) turn the 18-byte 12x12 1bpp glyph at
FONT + index*18 into a 16x12 4bpp sprite in the upload buffer, then copies
it to a VRAM glyph slot. One sprite per 2-byte code, drawn 14 or 16 px
apart. layout_string reads 2 bytes per character and is the only code that
reads the font, so hooks there cover every screen.

English is encoded 1 byte per letter: ASCII with the top bit set (0x20-0x7E
-> 0xA0-0xFE), two letters per 2-byte code 0xA0A0-0xFEFE. No Japanese text
uses a lead byte >= 0xA0 (the font stops at 0x9872), and no byte >= 0x80 is
a dialogue control code, so these codes are free. An odd run ends with the
pad byte '#' (0xA3), which takes no room.

Three patch sites (game-internals §6f):
  - layout_string's start (0x8004F28C): notes whether add_text was called
    from the dialogue code (speak/renderer 0x8007EF48-0x80082760, or the
    second renderer's label and line functions 0x80050DFC-0x8005142C), and
    forgets the previous string's run.
  - layout_string's lookup (0x8004F2CC): a letter-pair code, or in dialogue a
    Japanese code right after one, calls render_glyph(-1) instead of the
    game's lookup; other codes take exactly the original path.
  - render_glyph's call to the expander (0x8004F390): index -1 writes the
    sprite itself, any other index goes to the game's expander unchanged.
Outside dialogue the sprite writer places the second letter halfway
through the game's current advance. In dialogue it draws the k-th 14 px
slice of the proportionally spaced run (tokipatch/vwf.py is the reference).

Code and data go into three functions of the EXE that nothing calls (no
jal, j, pointer or lui/addiu pair for them in the EXE, any overlay, or any
file on the disc; and execution breakpoints never fired while playing;
game-internals §6f):
  0x8004443C (708 bytes):  hooks, the sprite writer's main loop
  0x8004B778 (948 bytes):  letter reader, monospaced path, end of a slice, the
                           extension segment's loader (segment.py), the strcat
                           wrapper (grammar.py), the speaker label's x
                           (labels.py), variables, glyph rows
  0x80054C74 (504 bytes):  ink measuring, split choice, Japanese glyph reader, drawing
The 5x12 font (96 x 8 bytes) and the label advance table (labels.py, 96
bytes) are in the extension segment (segment.py).
"""

from __future__ import annotations

import struct
import zlib
from typing import List

from . import grammar, labels, mips, pairfont, segment, vwf

EXE_RAM_BASE = 0x80040800
GLYPH_ADVANCE = 0x800B3F6A         # byte set by 0x8004E750, also used by the sprite drawer
FONT_ADDR = 0x800B6D50              # the game font (font.FONT_ADDR)
GLYPH_BYTES = 18
RANGE_TABLE_SECOND = 0x800B4030     # font range table, second entry (font.py)

ENTRY_SITE = 0x8004F28C             # layout_string: `sw t6,0x34(sp); move v0,s1`
ENTRY_SITE_ORIGINAL = bytes.fromhex("3400aeaf25102002")
LAYOUT_LOOP = 0x8004F294            # layout_string: top of the per-character loop
HOOK_SITE = 0x8004F2CC              # layout_string: first instruction after the code is read
HOOK_RESUME = 0x8004F2D8            # layout_string: `sltu at, t0, t1` (code < first range?)
# What's at HOOK_SITE in the original:  lui t1, 0x800b ; lhu t1, 0x402c(t1)
HOOK_SITE_ORIGINAL = bytes.fromhex("0b80093c2c402995")
RENDER_GLYPH = 0x8004F364
EXPAND_SITE = 0x8004F390            # render_glyph: `jal 0x8004F4F0` (the glyph expander)
EXPAND_SITE_ORIGINAL = bytes.fromhex("3c3d010c")
EXPANDER = 0x8004F4F0
# add_text's frame is 0x28 bytes with ra at +0x14, layout_string's 0x50, so
# at layout_string's start add_text's return address is at sp + 0x64.
ADD_TEXT_RA = 0x64
# Callers of add_text whose text is dialogue (game-internals §6f): speak
# 0x8007EF48 and the dialogue renderer 0x80081190 (to 0x8008275C), and the
# second renderer's per-line function 0x80051010 (to 0x80051424), from its
# speaker label 0x80050DFC on (label_c, rewritten by character_names.json;
# then box 0x80050E8C, which draws through the line function): the labels
# are family names since 2026-11-29 and monospaced ones ran into the bracket.
DIALOGUE = ((0x8007EF48, 0x80082760), (0x80050DFC, 0x8005142C))

CODE_ADDR, CODE_SIZE, CODE_CRC32 = 0x8004443C, 708, 0x95CF8D48
NARROW_ADDR, NARROW_SIZE, NARROW_CRC32 = 0x8004B778, 948, 0xC57F80EA
EXTRA_ADDR, EXTRA_SIZE, EXTRA_CRC32 = 0x80054C74, 504, 0x14A0A54A
UNUSED = ((CODE_ADDR, CODE_SIZE, CODE_CRC32), (NARROW_ADDR, NARROW_SIZE, NARROW_CRC32),
          (EXTRA_ADDR, EXTRA_SIZE, EXTRA_CRC32))

FIRST_CHAR = 0x20                   # narrow font covers ASCII 0x20-0x7F
CHAR_COUNT = 96
ENTRY_BYTES = 8                     # 12 rows x 5 bits, as two little-endian words
SLICE_INDEX = 0xFFFFFFFF            # the render_glyph index that means "our sprite"

# Variables, at VARS (word offsets).
V_RUN, V_LAST, V_PROP, V_RP, V_RH, V_PS, V_PC = 0, 4, 8, 12, 16, 20, 24
VARS_BYTES = 28
ROWS_BYTES = 24                     # 12 halfwords: the current glyph's rows


def encode_char(ch: str) -> int:
    """The byte for one English character (a stand-in's spare code for the
    long dash, pairfont.STAND_INS)."""
    return pairfont.code(ch) | 0x80


def narrow_font() -> bytes:
    """The 5x12 font table: per character, rows 0-5 then rows 6-11, each row
    5 bits (bit 4 = leftmost pixel) at bit 5*r of its word."""
    out = bytearray()
    for code in range(FIRST_CHAR, FIRST_CHAR + CHAR_COUNT):
        ch = pairfont.char(code)
        rows = pairfont.letter_rows(ch) if pairfont.supported(ch) else [0] * 12
        words = [0, 0]
        for y, bits in enumerate(rows):
            words[y // 6] |= bits << (5 * (y % 6))
        out += struct.pack("<II", *words)
    return bytes(out)


# Region A: the hooks and the sprite writer's main loop.
MAIN_SOURCE = """
entry:                          ; layout_string(string) starts; t6 stored in the delay slot
    lw    t7, ADD_TEXT_RA(sp)   ; who called add_text
    lui   t8, %hi(VARS)
    addiu t8, t8, %lo(VARS)
    sw    zero, V_LAST(t8)      ; no run yet
    lui   t9, %hi(DIALOGUE1)
    addiu t9, t9, %lo(DIALOGUE1)
    subu  t9, t7, t9
    sltiu t6, t9, DIALOGUE1_SIZE
    lui   t9, %hi(DIALOGUE2)
    addiu t9, t9, %lo(DIALOGUE2)
    subu  t9, t7, t9
    sltiu t9, t9, DIALOGUE2_SIZE
    or    t6, t6, t9
    sw    t6, V_PROP(t8)        ; 1: proportional (dialogue)
    j     LAYOUT_LOOP
    move  v0, s1                ; the instruction the entry site replaced

hook:                           ; t0 = character code, s1 = the byte after it
    lui   t8, %hi(VARS)
    addiu t8, t8, %lo(VARS)
    lw    t4, V_LAST(t8)
    addiu t9, s1, -2            ; t9 = this code's address
    srl   t2, t0, 8
    sltiu at, t2, 0xA0
    beqz  at, pair
    addiu t5, t9, -2            ; the code before it
    lw    t3, V_PROP(t8)
    ori   t6, zero, 0x8141
    subu  t6, t0, t6
    beqz  t3, orig              ; Japanese outside dialogue: the game's path
    sltiu t6, t6, KANJI_SPAN    ; 1 for 0x8141-0x9872 (0x8140 ends a run)
    bne   t4, t5, orig          ; not inside a run
    nop
    beqz  t6, orig
    nop
emit:
    sw    t9, V_LAST(t8)
    jal   RENDER_GLYPH
    addiu a0, zero, -1          ; our sprite
    j     LAYOUT_LOOP
    move  v0, s1                ; as the game's own glyph path leaves
pair:
    beq   t4, t5, emit
    nop
    b     emit
    sw    t9, V_RUN(t8)         ; a new run starts here
orig:
    lui   t1, 0x800b            ; the two instructions the hook site replaced,
    lhu   t1, 0x402c(t1)        ; then back into the game's range lookup
    j     HOOK_RESUME
    nop                         ; (load delay for t1)

expand:                         ; render_glyph's call to the expander (a0 index, a1 sprite)
    addiu at, zero, -1
    bne   a0, at, EXPANDER      ; not ours: the game's own expander
    nop
    move  a0, ra                ; keep the return address
    move  t0, a1
    addiu t1, a1, SLICE_BYTES
clear:
    sw    zero, 0(t0)
    addiu t0, t0, 4
    bne   t0, t1, clear
    nop
    lui   t8, %hi(VARS)
    addiu t8, t8, %lo(VARS)
    lw    a3, V_LAST(t8)
    lw    t1, V_PROP(t8)
    lw    t2, V_RUN(t8)
    beqz  t1, mono
    addiu t7, zero, -1          ; (delay) plot mask: every column
    subu  a2, a3, t2
    srl   a2, a2, 1             ; slice index
    bnez  a2, resume
    nop
    move  a3, t2                ; slice 0: from the start of the run
    move  v1, zero
    move  t8, zero
    b     glyph
    move  t9, zero
resume:                         ; where the last slice stopped
    lw    a3, V_RP(t8)
    lw    v1, V_RH(t8)
    lw    t9, V_PC(t8)
    lw    t8, V_PS(t8)
glyph:                          ; a3 = code, v1 = which letter, t8/t9 = pen slice/column
    lbu   t0, 0(a3)
    lbu   t1, 1(a3)
    beqz  t0, finish
    nop
    beqz  t1, finish
    sltiu at, t0, 0xA0
    bnez  at, kanji
    nop
    beqz  v1, first
    addiu v0, t0, -0xA0
    addiu v0, t1, -0xA0
first:
    jal   letter                ; rows, t0 = all rows ORed
    nop
    b     measured
    nop
kanji:
    sll   t0, t0, 8
    or    v0, t0, t1
    ori   at, zero, 0x8141
    subu  at, v0, at
    sltiu at, at, KANJI_SPAN
    beqz  at, finish            ; 0x8140 or no glyph: the run ends
    nop
    jal   kanji_rows
    nop
measured:
    bnez  t0, inked
    sltiu at, v0, CHAR_COUNT    ; (delay) 1 for a letter
    beqz  at, advance           ; a blank Japanese glyph
    addiu t9, t9, KANJI_BLANK_ADVANCE
    addiu t9, t9, MINUS_KANJI_BLANK
    bnez  v0, advance           ; a blank letter other than space: no room
    nop
    b     advance
    addiu t9, t9, SPACE_ADVANCE
inked:
    jal   bbox                  ; t1 = blank columns on the left, t2 = ink width
    nop
    move  v0, t2                ; ink width, kept across plot
    addiu t7, zero, -1          ; plot every column
    addu  at, t9, t2
    sltiu at, at, SPRITE_PLUS_1
    bnez  at, whole
    nop
    jal   split                 ; t4 = last glyph column in this slice, or -1
    nop
    addiu t7, zero, -1          ; split used t7
    slt   at, t4, zero
    bnez  at, bump
    addiu t5, t4, 1             ; (delay)
    sltu  at, a2, t8            ; split glyph in a later slice: stop
    bnez  at, finish
    srlv  t7, t7, t5            ; (delay) mask of the columns after the split
    bne   t8, a2, right_part
    nop
    nor   t7, t7, zero          ; the columns up to the split
    jal   plot
    nop
    b     finish                ; its other part goes into the next slice
    nop
right_part:
    addiu at, t8, 1
    bne   at, a2, moved         ; not the slice before this one: nothing here
    nop
    addiu t9, t9, MINUS_SLICE   ; drawn from the previous slice's column
    jal   plot
    nop
    b     moved
    addiu t9, t9, SLICE
bump:                           ; no safe column: start at the next slice
    addiu t8, t8, 1
    move  t9, zero
whole:
    sltu  at, a2, t8
    bnez  at, finish            ; past this slice: stop, resume here next time
    nop
    bne   t8, a2, moved
    nop
    jal   plot
    nop
moved:
    lbu   at, 0(a3)
    addu  t9, t9, v0
    sltiu at, at, 0xA0          ; 1 for a Japanese glyph: one more px of gap
    addu  t9, t9, at
    addiu t9, t9, LETTER_GAP
advance:
    sltiu at, t9, SLICE
    bnez  at, next
    nop
    addiu t9, t9, MINUS_SLICE
    b     advance
    addiu t8, t8, 1
next:
    lbu   at, 0(a3)
    nop
    sltiu at, at, 0xA0
    bnez  at, step              ; a Japanese code is one glyph
    nop
    bnez  v1, step
    nop
    b     glyph
    addiu v1, zero, 1           ; the pair's second letter
step:
    addiu a3, a3, 2
    b     glyph
    move  v1, zero
"""

# Region B: the letter reader (NARROW, the font, is in the extension
# segment), the monospaced path, the end of a slice; then
# segment.LOADER_SOURCE, the variables and the glyph rows.
HELPER_SOURCE = """
letter:                         ; v0 = letter index -> ROWS (bit 11 leftmost), t0 = rows ORed
    lui   t1, %hi(NARROW)
    addiu t1, t1, %lo(NARROW)
    sll   t2, v0, 3
    addu  t1, t1, t2
    lw    t2, 0(t1)
    lw    t3, 4(t1)
    lui   t4, %hi(ROWS)
    addiu t4, t4, %lo(ROWS)
    move  t0, zero
    addiu t5, zero, 6
letter_row:
    andi  t6, t2, 31
    sll   t6, t6, 7
    sh    t6, 0(t4)
    or    t0, t0, t6
    andi  t6, t3, 31
    sll   t6, t6, 7
    sh    t6, 12(t4)
    or    t0, t0, t6
    srl   t2, t2, 5
    srl   t3, t3, 5
    addiu t5, t5, -1
    bnez  t5, letter_row
    addiu t4, t4, 2
    jr    ra
    move  t1, zero              ; no trim for mono, bbox sets it for dialogue

mono:                           ; outside dialogue: two equal cells, untrimmed
    lbu   v0, 0(a3)
    jal   letter
    addiu v0, v0, -0xA0
    jal   plot
    move  t9, zero
    lbu   v0, 1(a3)
    jal   letter
    addiu v0, v0, -0xA0
    lui   t9, %hi(GLYPH_ADVANCE)
    lbu   t9, %lo(GLYPH_ADVANCE)(t9)
    jal   plot
    srl   t9, t9, 1             ; 8 px on the name grid, 7 elsewhere
    jr    a0
    nop

finish:                       ; this slice is done: where the next one starts
    lui   t0, %hi(VARS)
    addiu t0, t0, %lo(VARS)
    sw    a3, V_RP(t0)
    sw    v1, V_RH(t0)
    sw    t8, V_PS(t0)
    sw    t9, V_PC(t0)
    jr    a0
    nop
"""

# Region C: measuring ink, choosing a split, reading a
# Japanese glyph, drawing.
EXTRA_SOURCE = """

bbox:                           ; t0 = rows ORed (non-zero) -> t1 blank left columns, t2 ink width; t0 is lost
    addiu t1, zero, -1
    move  t3, t0
bb_left:                        ; one pass per blank column, plus one
    andi  at, t3, 0x800
    sll   t3, t3, 1
    beqz  at, bb_left
    addiu t1, t1, 1
    addiu t2, zero, 13
    subu  t2, t2, t1
bb_right:                       ; (t0 isn't needed after this)
    andi  at, t0, 1
    srl   t0, t0, 1
    beqz  at, bb_right
    addiu t2, t2, -1
    jr    ra
    nop

split:                          ; t1 left, t2 width, t9 column -> t4 last column here, or -1
    lui   t4, %hi(ROWS)
    addiu t4, t4, %lo(ROWS)
    move  t0, zero              ; bit 11-left-x: ink at (x, y) and (x+1, y+1) in some row
    move  t7, zero              ; ... in two rows or more
    move  t6, zero              ; pass 0: no pixel may be shaded; pass 1: one may
    addiu t5, zero, 11
sp_rows:
    lhu   t3, 0(t4)
    lhu   at, 2(t4)
    addiu t4, t4, 2
    sll   at, at, 1
    and   t3, t3, at
    and   at, t0, t3
    or    t7, t7, at
    addiu t5, t5, -1
    bnez  t5, sp_rows
    or    t0, t0, t3
sp_pass:
    addiu t5, t1, 20            ; glyph column 0 to bit 31
    sllv  t0, t0, t5
    addiu t3, zero, 15          ; the last sprite column drawn here: 15, 14, 13
sp_try:
    subu  t4, t3, t9            ; the glyph column at it
    addiu t5, t2, -2
    sltu  at, t5, t4            ; both parts must hold a column (negative is huge)
    bnez  at, sp_next
    sllv  t5, t0, t4            ; (delay) its bit to bit 31
    bgez  t5, sp_done           ; no shading across it: split here
    nop
sp_next:
    addiu t3, t3, -1
    slti  at, t3, 13
    beqz  at, sp_try
    addiu t4, zero, -1          ; (delay) none found yet
    bnez  t6, sp_done           ; both passes done: move the glyph instead
    addiu t6, zero, 1
    b     sp_pass
    move  t0, t7
sp_done:
    jr    ra
    nop

kanji_rows:                     ; v0 = code -> ROWS, t0 = all rows ORed
    lui   t1, %hi(RANGE_TABLE_SECOND)
    addiu t1, t1, %lo(RANGE_TABLE_SECOND)
kr_find:                        ; the game's lookup: the last range starting <= code
    lhu   t2, 0(t1)
    nop
    sltu  at, v0, t2
    beqz  at, kr_find
    addiu t1, t1, 4
    lhu   t2, -8(t1)
    lhu   t3, -6(t1)
    subu  t2, v0, t2            ; (t2 was loaded two instructions ago)
    addu  t2, t2, t3            ; glyph index
    sll   t3, t2, 4
    sll   t2, t2, 1
    addu  t2, t2, t3            ; x 18 bytes
    lui   t1, %hi(FONT)
    addiu t1, t1, %lo(FONT)
    addu  t1, t1, t2
    lui   t4, %hi(ROWS)
    addiu t4, t4, %lo(ROWS)
    move  t0, zero
    addiu t5, zero, 6
kr_row:                         ; two 12-bit rows from 3 bytes
    lbu   t2, 0(t1)
    lbu   t3, 1(t1)
    lbu   t6, 2(t1)
    sll   t2, t2, 4
    srl   t7, t3, 4
    or    t2, t2, t7
    sh    t2, 0(t4)
    or    t0, t0, t2
    andi  t3, t3, 15
    sll   t3, t3, 8
    or    t3, t3, t6
    sh    t3, 2(t4)
    or    t0, t0, t3
    addiu t1, t1, 3
    addiu t5, t5, -1
    bnez  t5, kr_row
    addiu t4, t4, 4
    jr    ra
    nop

plot:                           ; ROWS, t1 blank columns trimmed, ink's left edge at sprite
                                ; column t9 (may be -1..-3), glyph columns masked by t7
    lui   t2, %hi(ROWS)
    addiu t2, t2, %lo(ROWS)
    addiu t3, t1, 20            ; glyph column 0 to bit 31
    addiu t1, t9, 16            ; then sprite column 0 to bit 15
    move  t4, a1
    addiu t5, zero, 12
plot_row:
    lhu   t6, 0(t2)
    move  t0, t4
    sllv  t6, t6, t3
    and   t6, t6, t7            ; columns left of the sprite are masked off
    srlv  t6, t6, t1
plot_px:
    beqz  t6, plot_next
    andi  at, t6, 0x8000
    beqz  at, plot_odd
    nop
    lbu   at, 0(t0)
    nop
    ori   at, at, 0x01          ; even column: low nibble
    sb    at, 0(t0)
plot_odd:
    andi  at, t6, 0x4000
    beqz  at, plot_step
    nop
    lbu   at, 0(t0)
    nop
    ori   at, at, 0x10
    sb    at, 0(t0)
plot_step:
    sll   t6, t6, 2
    andi  t6, t6, 0xFFFF
    b     plot_px
    addiu t0, t0, 1
plot_next:
    addiu t2, t2, 2
    addiu t5, t5, -1
    bnez  t5, plot_row
    addiu t4, t4, 8
    jr    ra
    nop
"""


def _symbols(vars_addr: int, rows_addr: int) -> dict:
    return {
        "LAYOUT_LOOP": LAYOUT_LOOP, "HOOK_RESUME": HOOK_RESUME, "RENDER_GLYPH": RENDER_GLYPH,
        "EXPANDER": EXPANDER, "FONT": FONT_ADDR,
        "RANGE_TABLE_SECOND": RANGE_TABLE_SECOND, "VARS": vars_addr, "ROWS": rows_addr,
        "ADD_TEXT_RA": ADD_TEXT_RA,
        "GLYPH_ADVANCE": GLYPH_ADVANCE,
        "DIALOGUE1": DIALOGUE[0][0], "DIALOGUE1_SIZE": DIALOGUE[0][1] - DIALOGUE[0][0],
        "DIALOGUE2": DIALOGUE[1][0], "DIALOGUE2_SIZE": DIALOGUE[1][1] - DIALOGUE[1][0],
        "KANJI_SPAN": vwf.KANJI_END - (vwf.BLANK_CODE + 1), "CHAR_COUNT": CHAR_COUNT,
        "SLICE": vwf.SLICE, "MINUS_SLICE": -vwf.SLICE, "SPRITE_PLUS_1": vwf.SPRITE + 1,
        "SLICE_BYTES": vwf.SLICE_BYTES, "SPACE_ADVANCE": vwf.SPACE_ADVANCE,
        "LETTER_GAP": vwf.LETTER_GAP, "KANJI_BLANK_ADVANCE": vwf.KANJI_BLANK_ADVANCE,
        "MINUS_KANJI_BLANK": -vwf.KANJI_BLANK_ADVANCE,
        "V_RUN": V_RUN, "V_LAST": V_LAST, "V_PROP": V_PROP, "V_RP": V_RP, "V_RH": V_RH,
        "V_PS": V_PS, "V_PC": V_PC,
    }


def _labels(source: str, origin: int) -> dict:
    """Addresses of the labels in `source` placed at `origin`."""
    out, n = {}, 0
    for line in mips._lines(source):
        if line.endswith(":"):
            out[line[:-1]] = origin + 4 * n
        else:
            n += 1
    return out


def _size(source: str) -> int:
    return 4 * sum(1 for x in mips._lines(source) if not x.endswith(":"))


def build(font_addr: int, seg_sectors: int, widths_addr: int = 0):
    """Return (sites, {region address: bytes}, summary) of everything the hook writes.

    Region A holds MAIN_SOURCE; region B HELPER_SOURCE, the segment loader,
    the strcat wrapper (grammar.py), label_x (labels.py),
    the variables and the glyph rows; region C EXTRA_SOURCE. `font_addr` is
    the narrow font's address in the extension segment, `widths_addr` the
    label advance table's, `seg_sectors` the segment's size on disc.
    """
    region_b = (HELPER_SOURCE + segment.LOADER_SOURCE + grammar.STRCAT_SOURCE
                + labels.LABEL_SOURCE)
    parts = [(MAIN_SOURCE, CODE_ADDR), (region_b, NARROW_ADDR), (EXTRA_SOURCE, EXTRA_ADDR)]
    vars_addr = NARROW_ADDR + _size(region_b)
    rows_addr = vars_addr + VARS_BYTES
    sym = _symbols(vars_addr, rows_addr)
    sym["NARROW"] = font_addr
    sym.update(segment.symbols(seg_sectors))
    sym.update(labels.symbols(widths_addr))
    names = [_labels(src, at) for src, at in parts]
    for la in names:
        sym.update(la)
    code = [mips.assemble(src, at, {k: v for k, v in sym.items() if k not in la})
            for (src, at), la in zip(parts, names)]
    regions = {
        CODE_ADDR: (code[0], CODE_SIZE),
        NARROW_ADDR: (code[1] + bytes(VARS_BYTES + ROWS_BYTES), NARROW_SIZE),
        EXTRA_ADDR: (code[2], EXTRA_SIZE),
    }
    for addr, (data, size) in regions.items():
        if len(data) > size:
            raise AssertionError(f"renderer hook: region {addr:#010x} overflows by "
                                 f"{len(data) - size} bytes")
    sites = {
        ENTRY_SITE: mips.assemble("j entry\nsw t6, 0x34(sp)", ENTRY_SITE, sym),
        HOOK_SITE: mips.assemble("j hook\nandi t0, v1, 0xffff", HOOK_SITE, sym),
        EXPAND_SITE: mips.assemble("jal expand", EXPAND_SITE, sym),
    }
    info = {"code": [len(c) for c in code], "vars": vars_addr, "rows": rows_addr,
            "symbols": sym, "free": {a: size - len(d) for a, (d, size) in regions.items()}}
    return sites, {a: d.ljust(size, b"\0") for a, (d, size) in regions.items()}, info


def _region(exe: bytearray, addr: int, size: int) -> slice:
    start = addr - EXE_RAM_BASE
    return slice(start, start + size)


def install(exe: bytearray, seg: "segment.Segment") -> List[str]:
    """Patch the hook and the segment loader into SLPM_86.053, and add the
    font to `seg` (after everything else that goes there). Returns log lines."""
    originals = {ENTRY_SITE: ENTRY_SITE_ORIGINAL, HOOK_SITE: HOOK_SITE_ORIGINAL,
                 EXPAND_SITE: EXPAND_SITE_ORIGINAL}
    checks = [(f"layout code at {a:#010x}", bytes(exe[_region(exe, a, len(o))]) == o)
              for a, o in originals.items()]
    for addr, size, crc in UNUSED:
        checks.append((f"unused function at {addr:#010x}",
                       zlib.crc32(exe[_region(exe, addr, size)]) == crc))
    for name, ok in checks:
        if not ok:
            raise ValueError(f"SLPM_86.053: {name} doesn't hold the expected original code; "
                             "is this the PlayStation the Best (SLPM-86053) executable?")
    widths_addr = seg.add(labels.widths())
    font_addr = seg.add(narrow_font())
    sites, regions, info = build(font_addr, seg.sectors(), widths_addr)
    for addr, code in list(sites.items()) + list(regions.items()):
        exe[_region(exe, addr, len(code))] = code
    log = segment.patch_exe(exe, EXE_RAM_BASE, info["symbols"]["seg_check"])
    log += grammar.patch_exe(exe, EXE_RAM_BASE, info["symbols"]["strcat_hook"])
    log += labels.patch_exe(exe, EXE_RAM_BASE, info["symbols"]["label_x"])
    free = ", ".join(f"{a:#010x}: {n}" for a, n in info["free"].items())
    return log + [f"renderer hook: layout_string {ENTRY_SITE:#010x}/{HOOK_SITE:#010x} and "
            f"render_glyph {EXPAND_SITE:#010x}; code {sum(info['code'])} bytes in 3 unused "
            f"functions (bytes free: {free})"]
