"""Right-aligning the speaker label in dialogue.

speak (0x8007EF48) draws a girl's label (`0x800CA188`, or one of the four
special Shiori/Yoshio literals) at x = -0x68 - 4 * strlen, then the bracket
「 at -0x56 (game-internals §6e). For Japanese, 7 px a byte, that ends the
label near the bracket. English letters are about 5 px a byte, so the
formula starts an 8-letter family name ("Fujisaki", "Kiyokawa") at -136,
over the box's left frame, with a wide gap before the bracket; and a single
linear formula can't fit both English and the player's Japanese name, which
SHUGAKU copies into the same buffer (game-internals §6e "Speaker labels").

So each of the ten sites calls `label_x` instead (LABEL_SOURCE, placed in
the EXE by renderer.build): it sums each letter's proportional advance from
a 96-byte table in the extension segment (vwf's rule: ink + 1 px, a space
3, the pad byte 0) and 14 px for each Japanese code, and returns the x that
ends the label's ink at RIGHT, 5 px before the bracket's ink (「's ink is
columns 6-9 of its cell at -0x56, so -80 to -77).

Two kinds of site:
- "buffer": `lh t, 0x286(sp)` (the strlen saved by the caller), then the
  three instructions of the formula; the label has just been sprintf'd
  ("%s ") to sp+0x68. They become `jal label_x; addiu a0, sp, 0x68;
  move a0, v0; nop`.
- "literal": `jal strlen` of the literal, then the formula on v0. The jal
  goes to label_x instead (same argument), the formula becomes
  `move a0, v0; nop; nop`.
At every site nothing branches into the replaced instructions and no
register they or label_x write (t0-t2, at, v0, a0) is read before it is
written again, up to the add_text call (checked when the sites were found,
with the EXE's own code; tools/check_renderer.py runs them).
"""

from __future__ import annotations

from typing import List

from . import mips, pairfont, vwf

RIGHT = -85                     # x just after the label's last ink column
JAPANESE_ADVANCE = 14           # a Japanese code's slot (monospaced, or ink + 2 <= 14)

LABEL_SOURCE = """
label_x:                        ; a0 = label (pairs and Shift-JIS, ends at a byte below 0x81) -> v0 = x
    lui   t1, %hi(LABEL_WIDTHS)
    addiu t1, t1, %lo(LABEL_WIDTHS)
    addiu v0, zero, LABEL_START
lx_next:
    lbu   t0, 0(a0)
    nop
    sltiu at, t0, 0xA0
    bnez  at, lx_wide
    addiu t2, t0, -0xA0
    addu  t2, t1, t2            ; a letter: its advance from the table
    lbu   t2, 0(t2)
    addiu a0, a0, 1
    b     lx_next
    subu  v0, v0, t2
lx_wide:
    sltiu at, t0, 0x81
    bnez  at, lx_done
    addiu a0, a0, 2
    b     lx_next
    addiu v0, v0, MINUS_JAPANESE
lx_done:
    jr    ra
    nop
"""

# (kind, strlen call, [(address, original word)] of the formula)
SITES = [
    ("buffer", 0x8007FB84, [(0x8007FBA8, "8602ae87"), (0x8007FBAC, "98ff0f24"),
                            (0x8007FBB0, "80c80e00"), (0x8007FBB4, "2320f901")]),
    ("buffer", 0x8007FC44, [(0x8007FC68, "8602b987"), (0x8007FC6C, "98ff0e24"),
                            (0x8007FC70, "80c01900"), (0x8007FC74, "2320d801")]),
    ("buffer", 0x8007FE48, [(0x8007FE6C, "8602af87"), (0x8007FE70, "98ff0e24"),
                            (0x8007FE74, "80c80f00"), (0x8007FE78, "2320d901")]),
    ("buffer", 0x800800A0, [(0x800800C4, "8602b887"), (0x800800C8, "98ff0e24"),
                            (0x800800CC, "80781800"), (0x800800D0, "2320cf01")]),
    ("buffer", 0x80080160, [(0x80080184, "8602af87"), (0x80080188, "98ff1824"),
                            (0x8008018C, "80c80f00"), (0x80080190, "23201903")]),
    ("literal", 0x800807C0, [(0x800807C8, "80c80200"), (0x800807CC, "98ff0e24"),
                             (0x800807D0, "2320d901")]),
    ("literal", 0x80080864, [(0x8008086C, "80c00200"), (0x80080870, "98ff0e24"),
                             (0x80080874, "2320d801")]),
    ("literal", 0x80080A94, [(0x80080A9C, "80c80200"), (0x80080AA0, "98ff0f24"),
                             (0x80080AA4, "2320f901")]),
    ("literal", 0x80080B38, [(0x80080B40, "80c00200"), (0x80080B44, "98ff0f24"),
                             (0x80080B48, "2320f801")]),
    ("buffer", 0x80081038, [(0x8008105C, "8602ae87"), (0x80081060, "98ff0f24"),
                            (0x80081064, "80c80e00"), (0x80081068, "2320f901")]),
]
STRLEN_CALL = "38b8020c"        # jal 0x800AE0E0


def advance(index: int) -> int:
    """A letter's advance in a proportional run (vwf.layout)."""
    left, width = vwf.ink(vwf.letter_rows(index))
    if width:
        return width + vwf.LETTER_GAP
    return vwf.SPACE_ADVANCE if index == 0 else 0


def widths() -> bytes:
    """The advance table label_x reads, one byte per letter code 0xA0-0xFF."""
    return bytes(advance(i) for i in range(0x60))


def symbols(widths_addr: int) -> dict:
    return {"LABEL_WIDTHS": widths_addr, "LABEL_START": RIGHT + vwf.LETTER_GAP,
            "MINUS_JAPANESE": -JAPANESE_ADVANCE}


def label_x(data: bytes) -> int:
    """What label_x returns for a label's bytes (the reference)."""
    x = RIGHT + vwf.LETTER_GAP
    i = 0
    while i < len(data):
        b = data[i]
        if b >= 0xA0:
            x -= advance(b - 0xA0)
            i += 1
        elif b >= 0x81:
            x -= JAPANESE_ADVANCE
            i += 2
        else:
            break
    return x


def encode(name: str) -> bytes:
    """An English label as the patcher writes it (pairs, odd runs padded)."""
    if len(name) % 2:
        name += vwf.PAD
    return bytes(pairfont.code(c) | 0x80 for c in name)


def patch_exe(exe: bytearray, base: int, helper: int) -> List[str]:
    """Point the ten label sites in speak at label_x."""
    sym = {"label_x": helper}
    for kind, call, formula in SITES:
        words = [(call, STRLEN_CALL)] if kind == "literal" else []
        for addr, original in words + formula:
            if bytes(exe[addr - base:addr - base + 4]).hex() != original:
                raise ValueError(f"SLPM_86.053: {addr:#010x} isn't speak's label code")
        if kind == "buffer":
            code = "jal label_x\naddiu a0, sp, 0x68\nmove a0, v0\nnop"
        else:
            exe[call - base:call - base + 4] = mips.assemble("jal label_x", call, sym)
            code = "move a0, v0\nnop\nnop"
        at = formula[0][0]
        exe[at - base:at - base + 4 * len(formula)] = mips.assemble(code, at, sym)
    return [f"labels: speak's {len(SITES)} speaker labels right-aligned by {helper:#010x}"]
