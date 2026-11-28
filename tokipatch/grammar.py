"""Reordering sentences the game assembles from fragments.

Some sentences are built by the code: a strcpy of the first piece into a
buffer, then strcat after strcat of literal fragments and values (a date,
a place, a name), in Japanese order (game-internals §6m: "4" 月 "30" 日 に、
place へ行かない？). English often needs the values in another order. In a
`strings` patch for such fragments, these tokens describe the reorder:

    {|}      ends a piece (written as byte 0x1F)
    {=}      starts the template (0x1E); only in the fragment appended last,
             which must begin with "{|}{=}"
    {$n}     in the template: piece n (1-14), each used at most once (0x10+n-1)

The buffer is cut into pieces at the separators: piece 1 is everything before
the first separator (values and literal text alike), piece 2 what follows
it up to the next, and so on, up to the template. When the last fragment
has been appended, the buffer becomes the template with each {$n} replaced
by its piece. Example, the phone invitation (TEL.EXN 0xCE24-0xCE34): the
code appends month, 月, day, 日, に、, place, へ行かない？; with 月 -> "{|}",
日 -> "{|}", に、 -> "{|}" and へ行かない？ -> "{|}{=}Shall we go to\n{$4}\non
{$1}/{$2}?" the pieces are month, day, "" and place.

The rewrite runs in the game's strcat: its BIOS trampoline (0x800AE100) jumps
to STRCAT_SOURCE (placed in the EXE by renderer.build), which calls the BIOS
strcat and then, if the appended text starts with 0x1F 0x1E, rebuilds the
buffer in place. The result is never longer than what was in the buffer, so
it can't overflow it; the buffer must hold the assembled Japanese-order text
with the template, as for any strcat (copy_limit, CodeBank).
"""

from __future__ import annotations

import re
from typing import List, Tuple

SEPARATOR = 0x1F
TEMPLATE = 0x1E
PIECE = 0x10
MAX_PIECES = 14
MAX_COPY = 0xFF                     # longer buffers are left alone

STRCAT = 0x800AE100                 # BIOS A(0x15) trampoline
STRCAT_ORIGINAL = bytes.fromhex("a0000a24" "08004001" "15000924")

_TOKEN = re.compile(r"\{\|\}|\{=\}|\{\$(\d+)\}")


def has_tokens(text: str) -> bool:
    return bool(_TOKEN.search(text))


def encode(text: str, encode_piece) -> bytes:
    """Encode a fragment with reorder tokens; `encode_piece` encodes the text
    between them (script.encode_english for pairs). Raises ValueError on a
    misplaced token."""
    out, pos, template, used = bytearray(), 0, False, set()
    for m in _TOKEN.finditer(text):
        out += encode_piece(text[pos:m.start()]) if m.start() > pos else b""
        tok = m.group(0)
        if tok == "{|}":
            if template:
                raise ValueError(f"{text!r}: {{|}} after the template")
            out.append(SEPARATOR)
        elif tok == "{=}":
            if template or not text.startswith("{|}{=}") or m.start() != 3:
                raise ValueError(f"{text!r}: a template fragment must begin with {{|}}{{=}}")
            template = True
            out.append(TEMPLATE)
        else:
            n = int(m.group(1))
            if not template:
                raise ValueError(f"{text!r}: {tok} outside the template")
            if not 1 <= n <= MAX_PIECES or n in used:
                raise ValueError(f"{text!r}: {tok}: pieces are 1-{MAX_PIECES}, each used once")
            used.add(n)
            out.append(PIECE + n - 1)
        pos = m.end()
    out += encode_piece(text[pos:]) if pos < len(text) else b""
    return bytes(out)


# printf conversions (the game's sprintf: "%s", "%d", "%2d", ...).
FORMAT = re.compile(r"%[-+ 0#]*\d*(?:\.\d+)?[sdiuxXc%]")


def encode_format(text: str, encode_piece) -> bytes:
    """A printf format: the text between conversions encoded, the
    conversions themselves as raw ASCII (sprintf must still see them)."""
    out, pos = bytearray(), 0
    for m in FORMAT.finditer(text):
        if m.start() > pos:
            out += encode_piece(text[pos:m.start()])
        out += m.group(0).encode("ascii")
        pos = m.end()
    if pos < len(text):
        out += encode_piece(text[pos:])
    return bytes(out)


def is_template(raw: bytes) -> bool:
    return raw[:2] == bytes([SEPARATOR, TEMPLATE])


def reorder(buf: bytes) -> bytes:
    """What the strcat hook does to the assembled buffer (no NUL)."""
    if TEMPLATE not in buf or len(buf) + 1 > MAX_COPY + 1:
        return buf
    head, template = buf.split(bytes([TEMPLATE]), 1)
    pieces: List[bytes] = head.split(bytes([SEPARATOR]))
    out = bytearray()
    for b in template:
        if PIECE <= b < PIECE + MAX_PIECES:
            k = b - PIECE
            if k < len(pieces):
                out += pieces[k]
        else:
            out.append(b)
    return bytes(out[:len(buf)])


# The strcat wrapper (symbols: BIOS_A = 0xA0). Registers: a0 dest, a1 src.
STRCAT_SOURCE = """
strcat_hook:                    ; the BIOS strcat, then the reorder (grammar.py)
    addiu sp, sp, -0x130        ; 0x100 bytes for a copy of the buffer
    sw    ra, 0x120(sp)
    sw    a0, 0x124(sp)
    sw    a1, 0x128(sp)
    addiu t2, zero, 0xA0
    jalr  t2                    ; A(0x15) strcat
    addiu t1, zero, 0x15
    lw    a1, 0x128(sp)
    lw    a0, 0x124(sp)
    lbu   t0, 0(a1)
    addiu t1, zero, 0x1F
    bne   t0, t1, sc_done
    lbu   t0, 1(a1)
    addiu t1, zero, 0x1E
    bne   t0, t1, sc_done
    move  t3, zero
sc_copy:                        ; copy the buffer (and its NUL) to the stack
    addu  t4, a0, t3
    lbu   t5, 0(t4)
    addu  t6, sp, t3
    sb    t5, 0(t6)
    beqz  t5, sc_copied
    addiu t3, t3, 1
    slti  t7, t3, 0x100
    bnez  t7, sc_copy
    nop
    b     sc_done               ; too long: left as it is
    nop
sc_copied:
    move  t4, sp                ; the template follows the first 0x1E
sc_find:
    lbu   t5, 0(t4)
    addiu t4, t4, 1
    bne   t5, t1, sc_find
    addu  t9, a0, t3            ; (delay) output limit: the old NUL
    addiu t9, t9, -1
    move  t6, a0
sc_out:
    lbu   t5, 0(t4)
    addiu t4, t4, 1
    beqz  t5, sc_end
    addiu t7, t5, -0x10         ; (delay) a piece number?
    sltiu t8, t7, 14
    bnez  t8, sc_seg
    sltu  t8, t6, t9            ; (delay) room for a byte?
    beqz  t8, sc_end
    nop
    sb    t5, 0(t6)
    b     sc_out
    addiu t6, t6, 1
sc_seg:                         ; piece t7: skip t7 separators in the copy
    move  t2, sp
sc_skip:
    beqz  t7, sc_piece
    nop
sc_skipb:
    lbu   t5, 0(t2)
    nop
    beqz  t5, sc_out            ; no such piece
    addiu t2, t2, 1
    addiu t5, t5, -0x1F
    bnez  t5, sc_skipb
    nop
    b     sc_skip
    addiu t7, t7, -1
sc_piece:                       ; copy it up to the next byte below 0x20
    lbu   t5, 0(t2)
    nop
    sltiu t8, t5, 0x20
    bnez  t8, sc_out
    sltu  t8, t6, t9            ; (delay)
    beqz  t8, sc_end
    nop
    sb    t5, 0(t6)
    addiu t6, t6, 1
    b     sc_piece
    addiu t2, t2, 1
sc_end:
    sb    zero, 0(t6)
sc_done:
    lw    ra, 0x120(sp)
    lw    v0, 0x124(sp)         ; strcat returns its destination
    jr    ra
    addiu sp, sp, 0x130
"""


def patch_exe(exe: bytearray, base: int, hook: int) -> List[str]:
    """Point the strcat trampoline at the wrapper."""
    from . import mips
    at = STRCAT - base
    if bytes(exe[at:at + 12]) != STRCAT_ORIGINAL:
        raise ValueError(f"SLPM_86.053: {STRCAT:#010x} isn't the BIOS strcat trampoline")
    exe[at:at + 8] = mips.assemble("j strcat_hook\nnop", STRCAT, {"strcat_hook": hook})
    return [f"grammar: strcat {STRCAT:#010x} -> {hook:#010x} (fragment reordering)"]
