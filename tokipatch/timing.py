"""Which dialogue strings must keep the original's display lines, and the
ceilings that hold for every string (docs/game-internals.md §6e).

Most strings may have any number of lines. The text box scrolls one line at
a time from the 4th line on and the page icon follows the last line; scene
code asks which line is being typed in only two places (Rei's entrance in
the prologue, and a SHOUGATU counter that starts with the first text line).
Strings with 8, 12 and 20 lines in place of one line played normally in a
date and at the Christmas party (game-internals §6e, "More lines than the
original, tested").

A string keeps the original's line structure (script.structure) when:
- it's a choice or reply list (it has {q} or {n}): the choice box also
  splits options on line breaks;
- it's one of the few choices that separate options with a line break only
  (CHOICES below, found from the section tables' speaker codes 03/08);
- its file is in FIXED_FILES, with the reason given there.

Anything not proven safe stays fixed. Move a file out of FIXED_FILES only
together with an on-screen test, written into docs/testing.md.
"""

from __future__ import annotations

from typing import Dict, Optional, Tuple

# File (as in translation JSON, without "CDROM/") -> why its strings keep
# the original's lines.
FIXED_FILES: Dict[str, str] = {
    "EXEDIR/NAME_ENT.EXN": "prologue: Rei's step waits for his 4th display line "
                           "(NAME_ENT 0x80148380, game-internals §6e)",
    "EXEDIR/TEL.EXN": "phone: drawn by the second renderer 0x80050E8C, speaker codes "
                      "unknown (menus may use lines as items); not tested with other line counts",
    "SLPM_86.053": "EXE strings: speaker codes unknown, both renderers; not tested "
                   "with other line counts",
}
# Not here (2026-12-04): SERIFU/ENDING.BIN and SERIFU/EPILOG.BIN. ENDING.EXN
# stacks the epilogue column by the renderer's y cursor, scrolls it until
# the cursor is past the top and keeps a moving window for the player's
# lines at the tree, whatever the line counts; nothing in it asks which line
# is typing (game-internals §6ac). Played with more and fewer lines than the
# Japanese in both files (testing.md "Free line counts in the ending").

# Choices whose options are separated by a line break, not {q} (speaker code
# 03 in their section tables): (file, offset).
CHOICES = frozenset({
    ("SERIFU/GEKO.BIN", 0x68F0),       # Mira, part 7 (game-internals §6n)
    ("SERIFU/EVENT_KI.BIN", 0x12D8),   # two options on two lines
    ("SERIFU/SHUGAKU.BIN", 0x132A4),   # the trip destination picker
})

# Ceilings for every dialogue string (game-internals §6e, "Overall ceilings").
# 20 lines and about 440 bytes / 220 glyphs were tested on screen; the hard
# limits are 52 text entries, 384 glyph slots and the speak function
# 0x8007EF48's strcpy to sp+0x7C of its 0x290-byte frame (532 bytes before
# it overwrites the arguments it saved at sp+0x294).
MAX_LINES = 20
MAX_GLYPHS = 220
MAX_BYTES = 440
# The second renderer 0x80050E8C (ETC, TEL, the EXE) strncpy's 256 bytes.
SECOND_RENDERER_FILES = frozenset({"EXEDIR/TEL.EXN", "EXEDIR/ETC.EXN", "SLPM_86.053"})
MAX_BYTES_SECOND = 255
# ENDING.EXN calls the renderer 0x80081190 itself, without speak: its copy
# at sp+0x8C runs into the renderer's line buffer at sp+0x2A4, so a string
# has 536 bytes with its NUL. Past them each copied line overwrites the
# string's tail: a 594-byte epilogue string (EPILOG.BIN 0xCA4) drew its last
# line repeated from byte 536 (2026-12-04, game-internals §6ac). The epilogue
# lays out all its strings at once, so its column as a whole must also fit
# the 384 glyph slots (tests/test_ending_layout.py).
ENDING_FILES = frozenset({"SERIFU/ENDING.BIN", "SERIFU/EPILOG.BIN"})
ENDING_LIMITS = (40, 384, 535)
# The renderer copies each display line to a 64-byte buffer after names
# are inserted (0x80051010); a cell is one byte, so this is the hard line cap.
MAX_LINE_BYTES = 63


def _short(file: str) -> str:
    file = file.upper().lstrip("/")
    return file[len("CDROM/"):] if file.startswith("CDROM/") else file


# Script files read by the talk runner (0x80082764), which draws every string
# through speak and the dialogue renderer, so the renderer hook lays their
# English out proportionally (game-internals §6f): their lines are measured
# in px. Other files (TEL, the EXE, NAME_ENT) are also drawn by helpers that
# keep monospaced pairs, so they stay measured in 7 px cells, which is never
# narrower than the proportional width.
PROPORTIONAL_DIRS = ("SERIFU/", "BUNKA/", "MASTER/", "TAIIKU/", "SHIAI/")


def proportional(file: str) -> bool:
    """Whether a dialogue file's lines are measured in px (see PROPORTIONAL_DIRS)."""
    return _short(file).startswith(PROPORTIONAL_DIRS)


def fixed_lines(file: str, offset: int, original: str) -> Optional[str]:
    """Why this string must keep the original's lines, or None if it's free."""
    if "{q}" in original or "{n}" in original:
        return "a choice or reply list ({q}/{n}): the choice box splits options on lines"
    short = _short(file)
    if (short, offset) in CHOICES:
        return "a choice whose options are separated by line breaks"
    return FIXED_FILES.get(short)


def max_bytes(file: str) -> int:
    return MAX_BYTES_SECOND if _short(file) in SECOND_RENDERER_FILES else MAX_BYTES


def limits(file: str) -> Tuple[int, int, int]:
    """(max lines, max glyphs, max bytes) for a string of this file."""
    if _short(file) in ENDING_FILES:
        return ENDING_LIMITS
    return MAX_LINES, MAX_GLYPHS, max_bytes(file)
