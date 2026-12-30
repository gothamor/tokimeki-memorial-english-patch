"""Applies translation files (JSON) to the data track.

A translation file can contain:

  "strings": in-place text replacements
      {"file", "offset", "original", "text", "encoding"?, "slot"?}
      `encoding` is "pairs" (default: English letter pairs, 1 byte per letter,
      composed on the fly by the renderer hook; see font.py, renderer.py) or
      "fullwidth" (each letter as a full-width Shift-JIS character, 2 bytes
      and 12 px per letter). As in dialogue, "\n" stands for the 0x20 line
      break and "{G}"-style tokens for control bytes, in both "original" and
      "text" (overlay strings the dialogue renderer draws contain them), and
      a "pairs" text may contain full-width characters ("○", "『").
      `slot` (optional) is the size of a fixed-size record the string starts
      (e.g. 33 for the DATE.EXN place-name table, game-internals 6l). Only
      for tables whose record size is proven from the code that reads them.
      Every byte from the original's end to the slot's end must be NUL; the
      English (plus its NUL) may then use the whole slot.
      English too long for its place goes to the string bank in the
      extension segment when the code reaches the string only through
      `lui` pairs that serve it alone and hand it to a function that draws
      it without copying (CodeBank). `"bank": true` moves it in any case the
      code allows (other callers, pointer words); `"bank": false` never
      does. A string the code copies (strcpy, strcat, ...) moves only with
      `"copy_limit": N`, the destination buffer's proven size in bytes.

  "images":  pixels copied from an 8-bit indexed PNG into a 4/8bpp bitmap
      {"file", "png", "pixels", "stride", "x", "y", "rects", "original_crc32", "bpp"?}
      `pixels` is the file offset of the bitmap, `stride` its width in bytes,
      (x, y) where the PNG's top-left lands, and `rects` the [x, y, w, h] areas
      of the PNG to copy (everything else is left alone). `bpp` is 8 (default)
      or 4 (two pixels per byte, low nibble first). `original_crc32` is the
      CRC32 of the replaced pixel values, one byte per pixel, row by row.

  "bytes":   raw byte replacements, for code/data hacks
      {"file", "offset", "original", "replacement", "comment"}
      `original` and `replacement` are hex strings of equal length; the
      patcher refuses to run unless the file holds exactly `original`.

  "dialogue": blocks of script strings that are repacked, not fitted in place
      {"file", "base", "max_cells"?, "share_identical"?,
       "lines": [{"offset", "original", "text"}]}
      `base` is the RAM address the file is loaded to (its string pointers
      are absolute). The space of every translated string is pooled, the
      English is packed into it, and every pointer is updated (script.py).
      Most strings may have any number of lines and are wrapped at spaces;
      choices and the strings tokipatch/timing.py lists keep the original's
      line breaks (prepare_dialogue). A line with an
      empty "text" is left untouched. With "share_identical": true, movable
      strings whose English encodes to the same bytes are stored once and
      all their pointers point at that copy (safe because the game copies a
      string before cutting it up; game-internals §6k).
      Movable strings that don't fit back into the file go to the string
      bank in the extension segment (segment.py), longest first. A string
      the code addresses that doesn't fit its own slot goes there by the
      same rules as `strings` (a line may carry "bank" and "copy_limit").

  "grow":    give a file more sectors (relocate.py)
      {"file", "sectors", "refs"?, "room"?}
      The file moves to free sectors and every read call that loads it gets
      the new LBA and count. A dialogue block in the same file may then use
      the new room. `refs` lists other constants holding its LBA ("CODE:0xADDR",
      each checked by hand); `room` is the evidence that the RAM after the
      file is free, when no other read in the same code already fills it.
"""

from __future__ import annotations

import json
import zlib
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable, Dict, List, Optional, Tuple

from . import coderefs, font, grammar, png, relocate, renderer, script, segment, text, timing
from .cd import DATA_SIZE, Track
from .iso9660 import Entry, list_files

EXPECTED_BOOT = b"cdrom:SLPM_86.053"
CHECKSUM_MARKER = b"\x12\x10"
ENCODINGS = ("pairs", "fullwidth")


@dataclass
class StringPatch:
    file: str
    offset: int
    original: str
    text: str
    source: str  # translation file it came from, for error messages
    encoding: str = "pairs"
    slot: Optional[int] = None
    bank: Optional[bool] = None         # None: only if it doesn't fit and it's safe
    copy_limit: Optional[int] = None


@dataclass
class ImagePatch:
    file: str
    png: Path
    pixels: int
    stride: int
    x: int
    y: int
    rects: List[List[int]]
    original_crc32: int
    source: str
    bpp: int = 8


@dataclass
class BytePatch:
    file: str
    offset: int
    original: bytes
    replacement: bytes
    comment: str
    source: str


@dataclass
class DialogueLine:
    offset: int
    original: str
    text: str
    bank: Optional[bool] = None
    copy_limit: Optional[int] = None


@dataclass
class DialogueBlock:
    file: str
    base: int
    lines: List[DialogueLine]
    source: str
    max_cells: int = script.MAX_CELLS
    share_identical: bool = False


@dataclass
class FileEdit:
    entry: Entry
    original: bytes
    data: bytearray
    log: List[str] = field(default_factory=list)
    moved_to: Optional[int] = None              # a grown file's new LBA (relocate.py)
    free_tail: Optional[Tuple[int, int]] = None  # the room a grow added, for dialogue


GrowPatch = relocate.GrowPatch


def load_translations(paths: List[Path]):
    """Return (strings, images, byte_patches, dialogue, grows) from the given JSON files."""
    groups = ([], [], [], [], [])
    for path in paths:
        try:
            _read_translation(Path(path), groups)
        except (ValueError, KeyError, TypeError, AttributeError) as ex:
            raise ValueError(f"{path}: {ex}") from None
    return groups


def _read_translation(path: Path, groups):
    strings, images, byte_patches, dialogue, grows = groups
    doc = json.loads(path.read_text(encoding="utf-8"))

    def english(entry):
        if not isinstance(entry.get("text"), str):
            raise ValueError(f"{entry.get('offset', '?')}: expected a string in 'text'")
        return entry["text"]

    for item in doc.get("strings", []):
        encoding = item.get("encoding", "pairs")
        if encoding not in ENCODINGS:
            raise ValueError(f"unknown encoding {encoding!r} (use {ENCODINGS})")
        strings.append(StringPatch(
            file=item["file"].upper().lstrip("/"),
            offset=int(item["offset"], 0),
            original=item["original"],
            text=english(item),
            source=path.name,
            encoding=encoding,
            slot=item.get("slot"),
            bank=item.get("bank"),
            copy_limit=item.get("copy_limit"),
        ))
        slot = strings[-1].slot
        if slot is not None and (not isinstance(slot, int) or slot < 2):
            raise ValueError(f"{item['offset']}: slot must be an integer >= 2")
    for item in doc.get("images", []):
        images.append(ImagePatch(
            file=item["file"].upper().lstrip("/"),
            png=path.parent / item["png"],
            pixels=int(item["pixels"], 0),
            stride=item["stride"],
            x=item["x"],
            y=item["y"],
            rects=item["rects"],
            original_crc32=int(item["original_crc32"], 0),
            source=path.name,
            bpp=item.get("bpp", 8),
        ))
        if images[-1].bpp not in (4, 8):
            raise ValueError(f"images support bpp 4 or 8, not {images[-1].bpp}")
    for item in doc.get("bytes", []):
        original = bytes.fromhex(item["original"])
        replacement = bytes.fromhex(item["replacement"])
        if len(original) != len(replacement):
            raise ValueError(f"bytes patch at {item['offset']} changes length")
        byte_patches.append(BytePatch(
            file=item["file"].upper().lstrip("/"),
            offset=int(item["offset"], 0),
            original=original,
            replacement=replacement,
            comment=item.get("comment", ""),
            source=path.name,
        ))
    for item in doc.get("dialogue", []):
        dialogue.append(DialogueBlock(
            file=item["file"].upper().lstrip("/"),
            base=int(item["base"], 0),
            lines=[DialogueLine(int(line["offset"], 0), line["original"], english(line),
                                line.get("bank"), line.get("copy_limit"))
                   for line in item["lines"]],
            source=path.name,
            max_cells=item.get("max_cells", script.MAX_CELLS),
            share_identical=bool(item.get("share_identical", False)),
        ))
    for item in doc.get("grow", []):
        grows.append(GrowPatch(
            file=item["file"].upper().lstrip("/"),
            sectors=int(item["sectors"]),
            source=path.name,
            refs=list(item.get("refs", [])),
            room=item.get("room", ""),
        ))


def check_disc(files: Dict[str, Entry], track: Track) -> None:
    cnf = files.get("SYSTEM.CNF")
    if cnf is None or EXPECTED_BOOT not in track.read_file(cnf.lba, cnf.size):
        raise ValueError("This doesn't look like Tokimeki Memorial: Forever with You "
                         "(PlayStation the Best, SLPM-86053).")


def has_checksum(data: bytes) -> bool:
    """Most data files end with a big-endian 16-bit byte sum + 12 10.

    The game verifies it after every load and silently retries forever on a
    mismatch (which shows up as a hang on a white or black screen).
    """
    return (len(data) >= 4 and data[-2:] == CHECKSUM_MARKER
            and sum(data[:-4]) & 0xFFFF == int.from_bytes(data[-4:-2], "big"))


def fix_checksum(data: bytearray) -> None:
    data[-4:-2] = (sum(data[:-4]) & 0xFFFF).to_bytes(2, "big")


class CodeBank:
    """Moves strings the code addresses into the extension segment's bank.

    The code reaches such a string through `lui` pairs (coderefs.py); each
    is rewritten to the bank address, and so is every aligned word that
    points at the string (in the file, and in the overlays for a string in
    the EXE). The original bytes stay where they were. Only the EXE and the
    overlays hold code, so only their strings can move.
    """

    EXE_BASE = 0x80040800
    OVERLAY_BASE = 0x80132000
    MAX_BYTES = 255                     # the second renderer strncpy's 256
    # Functions that draw or measure a string without copying it into a
    # buffer of the caller's (game-internals §6a, §6e).
    DRAWERS = {0x8004E788: "add_text", 0x80050D78: "message", 0x80050DFC: "label",
               0x80050E8C: "box", 0x80051010: "line", 0x800AE0E0: "strlen",
               0x800AEEB0: "strcmp", 0x800AEED0: "strncmp",
               0x8007EF48: "speak",            # copies into 532 bytes (§6e)
               0x8006612C: "title", 0x80066104: "title"}   # add_text + strlen

    def __init__(self, seg: segment.Segment, files: Dict[str, Entry],
                 read: Callable[[str], bytes], edit_for: Callable[[str, str], "FileEdit"]):
        self.seg, self.files, self.read, self.edit_for = seg, files, read, edit_for
        self._code: Dict[str, coderefs.CodeIndex] = {}
        self._words: Dict[str, script.WordIndex] = {}
        self.moved = 0

    def base(self, path: str) -> Optional[int]:
        if path == font.EXE:
            return self.EXE_BASE
        if path.startswith("CDROM/EXEDIR/") and path.endswith(".EXN"):
            return self.OVERLAY_BASE
        return None

    def _index(self, path: str):
        if path not in self._code:
            data = self.read(path)
            self._code[path] = coderefs.CodeIndex(data, self.base(path))
            self._words[path] = script.WordIndex(data)
        return self._code[path], self._words[path]

    def overlays(self) -> List[str]:
        # EVENT.EXN and GYOZI.EXN are never loaded (game-internals §3).
        return sorted(p for p in self.files if self.base(p) == self.OVERLAY_BASE
                      and p.rsplit("/", 1)[-1] not in ("EVENT.EXN", "GYOZI.EXN"))

    def plan(self, path: str, offset: int, size: int, forced: Optional[bool],
             copy_limit: Optional[int], pointers_done: bool = False):
        """Where the string is reached from, or a ValueError saying why it
        can't move: [(file, kind, ref or word offset)]."""
        base = self.base(path)
        if base is None:
            raise ValueError("only strings in the EXE and the overlays can go to the bank")
        if size > self.MAX_BYTES:
            raise ValueError(f"a bank string may be {self.MAX_BYTES} bytes at most")
        addr = base + offset
        found, notes = [], []
        places = [path] + (self.overlays() if path == font.EXE else [])
        for place in places:
            code, words = self._index(place)
            refs, unsafe = code.references(addr)
            pbase = self.base(place)
            if unsafe:
                u = unsafe[0]
                raise ValueError(f"{place} builds its address at {pbase + 4 * u.lui:#010x}, "
                                 f"but {u.reason}, so it can't move")
            for r in refs:
                at = f"{pbase + 4 * r.use:#010x}"
                if r.indexed:
                    raise ValueError(f"the code at {at} indexes from its address (a table?)")
                if r.copied:
                    if copy_limit is None:
                        raise ValueError(f"{r.copied} at {at} copies it; give \"copy_limit\" "
                                         "(the destination's proven size) to move it")
                    if size + 1 > copy_limit:
                        raise ValueError(f"{r.copied} at {at} copies it into {copy_limit} bytes; "
                                         f"the English needs {size + 1}")
                elif r.kind != "mem" and not any(r.call == f"{a:#010x}" or r.call == n
                                                 for a, n in self.DRAWERS.items()):
                    notes.append(f"{at} -> {r.call or 'no call seen'}")
                found.append((place, "code", r))
            if place != path or not pointers_done:
                for word, _ in words.pointers_into(0, addr, addr + 1):
                    found.append((place, "word", word))
                    notes.append(f"pointer word at {place} {word:#x}")
        if not found and not pointers_done:
            raise ValueError("no code or pointer that reaches it was found")
        if notes and not forced:
            raise ValueError("it is reached by code that isn't known to only draw it ("
                             + "; ".join(notes) + "); \"bank\": true moves it anyway")
        return found, notes

    def move(self, path: str, raw: bytes, found, data: Optional[bytearray] = None) -> int:
        """Put `raw` in the bank and repoint everything in `found`. `data` is
        the edit of `path` when the caller already holds it."""
        address = self.seg.add_string(raw)
        for place, kind, what in found:
            target = data if place == path and data is not None else self.edit_for(place, "bank").data
            if kind == "code":
                code = self._index(place)[0]
                for i in (what.lui, what.use):
                    if target[4 * i:4 * i + 4] != code.words[i].to_bytes(4, "little"):
                        raise ValueError(f"{place}: another patch changed the code at "
                                         f"{self.base(place) + 4 * i:#010x} that addresses "
                                         "a string moving to the bank")
                coderefs.repoint(target, what, address)
            else:
                target[what:what + 4] = address.to_bytes(4, "little")
        self.moved += 1
        return address


def _check_fragment(patch: StringPatch, new: bytes, bank: Optional[CodeBank], where: str) -> None:
    """A fragment with reorder tokens (grammar.py) must be copied into the
    buffer by the code (a template by strcat, which does the reorder);
    drawn directly, its marker bytes would show."""
    base = bank.base(patch.file) if bank is not None else None
    if base is None:
        raise ValueError(f"{where}: reorder tokens only work in code-built sentences (EXE, overlays)")
    refs, unsafe = bank._index(patch.file)[0].references(base + patch.offset)
    allowed = ("strcat",) if grammar.is_template(new) else ("strcat", "strcpy")
    if not refs or unsafe or any(r.copied not in allowed for r in refs):
        what = "appended by strcat" if grammar.is_template(new) else "copied by strcpy/strcat"
        raise ValueError(f"{where}: a fragment with reorder tokens must be {what}; found "
                         + (", ".join(r.copied or r.call or r.kind for r in refs) or "no lui pair")
                         + (" and unsafe references" if unsafe else ""))


def apply_string(patch: StringPatch, edit: FileEdit, pairs: font.PairEncoder,
                 bank: Optional[CodeBank] = None) -> None:
    where = f"{patch.source}: {patch.file} @ {patch.offset:#x}"
    data = edit.data
    # Written like dialogue: "\n" is the 0x20 line break and "{G}"-style
    # tokens are control bytes (overlay strings drawn by the dialogue
    # renderer use both); plain text encodes exactly as Shift-JIS.
    original = script.encode_original(patch.original)
    end = patch.offset + len(original)
    if bytes(data[patch.offset:end]) != original or data[end:end + 1] != b"\0":
        found = script.decode(bytes(data[patch.offset:end]))
        raise ValueError(f"{where}: expected {patch.original!r}, found {found!r}")

    if patch.slot is not None:
        # A fixed-size record: the string may fill it, but only if everything
        # after the original up to the record's end is NUL (nothing else is
        # stored there).
        if len(original) + 1 > patch.slot:
            raise ValueError(f"{where}: the original doesn't fit a {patch.slot}-byte slot")
        if patch.offset + patch.slot > len(data) or any(data[end:patch.offset + patch.slot]):
            raise ValueError(f"{where}: bytes after the original aren't all NUL up to "
                             f"the {patch.slot}-byte slot's end")
        capacity = patch.slot
    else:
        # The string owns its terminator plus any zero padding up to the next
        # 4-byte boundary (the compiler aligns string literals to 4 bytes).
        capacity = len(original) + 1
        while (patch.offset + capacity) % 4 and data[patch.offset + capacity] == 0:
            capacity += 1

    conversions = grammar.FORMAT.findall(patch.original)
    if conversions:
        # A printf format (sprintf "%sさん", the fortunes): the conversions
        # stay raw ASCII, in the same order; only the text around them is
        # encoded.
        if grammar.FORMAT.findall(patch.text) != conversions or grammar.has_tokens(patch.text):
            raise ValueError(f"{where}: a format string must keep its conversions "
                             f"{' '.join(conversions)} in order (found "
                             f"{' '.join(grammar.FORMAT.findall(patch.text)) or 'none'})")
        enc = ((lambda t: script.encode_english(t, pairs)[0]) if patch.encoding == "pairs"
               else text.encode)
        new = grammar.encode_format(patch.text, enc)
        max_letters = capacity - 1
    elif grammar.has_tokens(patch.text):
        if patch.encoding != "pairs":
            raise ValueError(f"{where}: reorder tokens need the pairs encoding")
        try:
            new = grammar.encode(patch.text, lambda t: script.encode_english(t, pairs)[0])
        except ValueError as ex:
            raise ValueError(f"{where}: {ex}") from None
        _check_fragment(patch, new, bank, where)
        max_letters = (capacity - 1) // 2 * 2
    elif patch.encoding == "pairs":
        # Same bytes as pairs.encode for plain ASCII; also takes "\n",
        # control tokens and full-width characters, as dialogue does.
        new = script.encode_english(patch.text, pairs)[0]
        max_letters = (capacity - 1) // 2 * 2
    else:
        new = text.encode(patch.text)
        max_letters = (capacity - 1) // 2
    if bank is not None and patch.bank is not False and patch.slot is None and (
            patch.bank or len(new) + 1 > capacity):
        try:
            found, notes = bank.plan(patch.file, patch.offset, len(new), patch.bank, patch.copy_limit)
        except ValueError as ex:
            if patch.bank:
                raise ValueError(f"{where}: can't go to the bank: {ex}") from None
            raise ValueError(f"{where}: {patch.text!r} needs {len(new) + 1} bytes "
                             f"but only {capacity} are available, and it can't go to the "
                             f"string bank: {ex}") from None
        address = bank.move(patch.file, new, found, data)
        edit.log.append(f"{patch.offset:#07x}: {patch.original}  ->  bank {address:#010x}: "
                        f"{patch.text}  ({len(found)} reference(s) repointed)")
        for note in notes:
            edit.log.append(f"    note: {note}; check it on screen")
        return
    if len(new) + 1 > capacity:
        raise ValueError(f"{where}: {patch.text!r} needs {len(new) + 1} bytes "
                         f"but only {capacity} are available "
                         f"(max {max_letters} characters with {patch.encoding} encoding)")
    data[patch.offset:patch.offset + capacity] = new.ljust(capacity, b"\0")
    edit.log.append(f"{patch.offset:#07x}: {patch.original}  ->  {patch.text}")
    # Japanese is 12 px per 2 bytes and pair/full-width English is 12 px per 2
    # bytes too, so anything longer than the original bytes draws wider.
    if len(new) > len(original):
        edit.log.append(f"    note: {len(new) * 6} px wide vs {len(original) * 6} px originally; "
                        "check it fits on screen")


def prepare_dialogue(file: str, offset: int, original: str, text: str,
                     pairs: font.PairEncoder, max_cells: int = script.MAX_CELLS):
    """Check one translated dialogue string and encode it.

    Returns (bytes, display line widths, final text); the final text is the
    English after automatic wrapping. Raises ValueError with the reason.
    Strings that must keep the original's lines (timing.fixed_lines) keep
    the full script.structure and aren't wrapped; all others keep only the
    speaker label and name codes (script.loose_structure), may have any
    number of lines, and have lines wider than the box broken at spaces.
    Files whose dialogue is drawn proportionally (timing.proportional) are
    measured in px (script.pixel_widths), the others in 7 px cells.
    """
    fixed = timing.fixed_lines(file, offset, original)
    proportional = timing.proportional(file)
    if fixed:
        final = text
        if script.structure(text) != script.structure(original):
            raise ValueError(f"the English must have the same line breaks, choices and name "
                             f"codes as the original ({script.structure(original)}), has "
                             f"{script.structure(text)} ({fixed}): {text!r}")
    else:
        final = script.wrap(text, pairs, max_cells, max_cells - 2, proportional)
        if script.loose_structure(text) != script.loose_structure(original):
            raise ValueError(f"the English must have the same speaker label and name codes as "
                             f"the original ({script.loose_structure(original) or 'none'}), has "
                             f"{script.loose_structure(text) or 'none'}: {text!r}")
    new, widths = script.encode_english(final, pairs)
    # Thought lines: the game draws "（" itself, and in some scripts "）" too
    # (EVENT_FU.BIN's thoughts don't contain it). Only close with ")" where
    # the Japanese does, or the bracket is drawn twice.
    if original.rstrip("\n").endswith("）") != final.rstrip("\n ").endswith(")"):
        raise ValueError(f"the English must end with ')' exactly when the original ends "
                         f"with '）' (the game draws the other brackets): {text!r}")
    if proportional:
        # Drawn proportionally (renderer.py, vwf.py): the limit is where a
        # max_cells line of monospaced pairs ended.
        limit = script.px_limit(max_cells)
        for n, px in enumerate(script.pixel_widths(final, pairs)):
            if px > limit:
                raise ValueError(f"display line {n + 1} is {px} px wide (max {limit}; a name "
                                 f"code counts as its longest name; a word can't be "
                                 f"wrapped): {final!r}")
    for n, cells in enumerate(widths):
        if cells > (timing.MAX_LINE_BYTES if proportional else min(max_cells, timing.MAX_LINE_BYTES)):
            raise ValueError(f"display line {n + 1} is {cells} cells wide (max {max_cells}; "
                             f"a letter is 1 cell, a name code counts as its longest name; "
                             f"a word can't be wrapped): {final!r}")
    lines, glyphs, size = len(widths), script.glyph_count(widths), len(new)
    max_lines, max_glyphs, max_size = timing.limits(file)
    if lines > max_lines or glyphs > max_glyphs or size > max_size:
        raise ValueError(f"the string is too long for one box: {lines} lines (max {max_lines}), "
                         f"{glyphs} glyphs (max {max_glyphs}), {size} bytes (max {max_size}): "
                         f"{final!r}")
    return new, widths, final


def apply_dialogue(block: DialogueBlock, edit: FileEdit, pairs: font.PairEncoder,
                   bank: Optional[segment.Segment] = None,
                   code_bank: Optional[CodeBank] = None) -> None:
    """Repack a block's translated strings into the space they occupied.

    Each string's slot is its bytes + NUL + zero padding to the next 4-byte
    boundary (as for in-place strings). All slots are pooled, the English is
    packed into the pool, and every pointer to a moved string is rewritten.
    Strings referenced from code, or by no pointer we can find, must fit in
    their own slot. If the pool is too small and a `bank` is given, the
    longest movable strings go to the extension segment's string bank until
    the rest fits.
    """
    data, orig = edit.data, edit.original
    index = script.WordIndex(orig)
    jobs, slots = [], {}
    for line in sorted((x for x in block.lines if x.text), key=lambda x: x.offset):
        raw_line = line
        where = f"{block.source}: {block.file} @ {line.offset:#x}"
        raw = script.encode_original(line.original)
        end = line.offset + len(raw)
        if bytes(data[line.offset:end]) != raw or data[end:end + 1] != b"\0":
            found = script.decode(script.read_string(orig, line.offset))
            raise ValueError(f"{where}: expected {line.original!r}, found {found!r}")
        capacity = len(raw) + 1
        while (line.offset + capacity) % 4 and data[line.offset + capacity] == 0:
            capacity += 1
        try:
            new, _, final = prepare_dialogue(block.file, line.offset, line.original,
                                             line.text, pairs, block.max_cells)
        except ValueError as ex:
            raise ValueError(f"{where}: {ex} (text: {line.text!r})") from None
        line = DialogueLine(line.offset, line.original, final)
        pointers = script.find_pointers(orig, block.base, line.offset)
        movable = bool(pointers) and not index.code_references(block.base, line.offset)
        line = DialogueLine(line.offset, line.original, final, raw_line.bank, raw_line.copy_limit)
        jobs.append((line, new, pointers, movable, where))
        slots[line.offset] = line.offset + capacity

    # Merge adjacent slots into spans and clear them.
    spans: List[List[int]] = []
    for start, stop in sorted(slots.items()):
        if spans and spans[-1][1] == start:
            spans[-1][1] = stop
        else:
            spans.append([start, stop])
    for start, stop in spans:
        for pos, target in index.pointers_into(block.base, start, stop):
            if target not in slots:
                raise ValueError(f"{block.source}: {block.file}: word at {pos:#x} points into "
                                 f"translated text at {target:#x}, not at a string start")
        data[start:stop] = bytes(stop - start)
    tail = getattr(edit, "free_tail", None)
    if tail and not getattr(edit, "tail_used", False):
        # The room a grow added (relocate.py), once per file.
        start, stop = tail
        if any(data[start:stop]):
            raise AssertionError(f"{block.file}: the grown tail isn't empty")
        spans.append([start, stop])
        edit.tail_used = True

    def take(free: List[List[int]], start: int, size: int) -> None:
        for span in free:
            if span[0] <= start and start + size <= span[1]:
                free.remove(span)
                free.extend(x for x in ([span[0], start], [start + size, span[1]]) if x[1] > x[0])
                free.sort()
                return
        raise AssertionError(f"{start:#x} isn't free")

    # Strings that can't move keep their own slot, unless the code that
    # addresses them can be repointed to the bank (CodeBank).
    fixed = [list(span) for span in spans]
    pinned, code_banked = {}, {}
    for line, new, pointers, movable, where in jobs:
        if not movable:
            capacity = slots[line.offset] - line.offset
            wants = line.bank or (line.bank is None and len(new) + 1 > capacity)
            if code_bank is not None and pointers and wants:
                try:
                    found, notes = code_bank.plan(block.file, line.offset, len(new), line.bank,
                                                  line.copy_limit, pointers_done=True)
                except ValueError as ex:
                    if line.bank or len(new) + 1 > capacity:
                        raise ValueError(f"{where}: the string is referenced from code and "
                                         f"can't go to the string bank ({ex}); the English "
                                         f"needs {len(new) + 1} bytes but only {capacity} "
                                         f"are available") from None
                else:
                    code_banked[line.offset] = (found, notes)
                    continue
            if len(new) + 1 > capacity:
                reason = "is referenced from code" if pointers else "has no pointer to it"
                raise ValueError(f"{where}: the string {reason}, so it can't move, and the "
                                 f"English needs {len(new) + 1} bytes but only {capacity} "
                                 f"are available")
            take(fixed, line.offset, len(new) + 1)
            pinned[line.offset] = line.offset
    total = sum(stop - start for start, stop in spans)
    packed = [job for job in jobs if job[0].offset not in code_banked]
    if block.share_identical:
        unique = {job[1] for job in packed if job[3]}
        needed = (sum(len(new) + 1 for new in unique)
                  + sum(len(job[1]) + 1 for job in packed if not job[3]))
    else:
        needed = sum(len(job[1]) + 1 for job in packed)

    banked = set()                              # English bytes that go to the bank

    def bytes_needed(rest) -> int:
        """Bytes the movable strings of `rest` take, as pack() stores them
        (one copy of each identical English when sharing)."""
        if block.share_identical:
            return (sum(len(new) + 1 for new in {job[1] for job in rest if job[3]})
                    + sum(len(job[1]) + 1 for job in rest if not job[3]))
        return sum(len(job[1]) + 1 for job in rest)

    def pack(order, best_fit: bool):
        """Place the movable strings; None if one doesn't fit anywhere."""
        free = [list(span) for span in fixed]
        placed, shared = dict(pinned), {}       # shared: English bytes -> its copy
        for line, new, pointers, movable, where in order:
            if not movable or new in banked:
                continue
            if block.share_identical and new in shared:
                placed[line.offset] = shared[new]
                continue
            fits = [x for x in free if x[1] - x[0] >= len(new) + 1]
            if not fits:
                return None
            span = min(fits, key=lambda x: (x[1] - x[0], x[0])) if best_fit else fits[0]
            placed[line.offset] = shared[new] = span[0]
            take(free, span[0], len(new) + 1)
        return placed

    # First fit in file order. The pool is often split into small gaps
    # between pointer lists (DATE_FU.BIN), where that can strand a long
    # string; then place the longest strings first, each in the tightest gap.
    # The fallback only runs when first fit fails, so blocks that already fit
    # keep their exact layout.
    longest = sorted(jobs, key=lambda job: (-len(job[1]), job[0].offset))
    placed = pack(jobs, best_fit=False)
    if placed is None:
        placed = pack(longest, best_fit=True)
    if placed is None and bank is not None:
        # Move the longest strings to the bank, one at a time, until the
        # rest packs; skip packing while they can't fit even in total.
        for line, new, pointers, movable, where in longest:
            if not movable or new in banked:
                continue
            banked.add(new)
            rest = [job for job in jobs if job[1] not in banked]
            if bytes_needed(rest) > total:
                continue
            placed = pack(rest, best_fit=False) or pack(
                [job for job in longest if job[1] not in banked], best_fit=True)
            if placed is not None:
                break
    if placed is None:
        raise ValueError(f"{block.source}: {block.file}: the English doesn't fit in the "
                         f"space of the original strings ({needed} bytes needed, "
                         f"{total} available)")

    in_bank = 0
    for line, new, pointers, movable, where in jobs:
        if line.offset in code_banked:
            found, notes = code_banked[line.offset]
            address = code_bank.move(block.file, new, found, data)
            for p in pointers:
                data[p:p + 4] = address.to_bytes(4, "little")
            edit.log.append(f"{line.offset:#07x} -> bank {address:#010x} ({len(found)} code "
                            f"reference(s) repointed): {line.text!r}")
            for note in notes:
                edit.log.append(f"    note: {note}; check it on screen")
            in_bank += 1
            continue
        if movable and new in banked:
            address = bank.add_string(new)
            for p in pointers:
                data[p:p + 4] = address.to_bytes(4, "little")
            edit.log.append(f"{line.offset:#07x} -> bank {address:#010x}: {line.text!r}")
            in_bank += 1
            continue
        at = placed[line.offset]
        data[at:at + len(new)] = new
        for p in pointers:
            data[p:p + 4] = (block.base + at).to_bytes(4, "little")
        edit.log.append(f"{line.offset:#07x} -> {at:#07x}: {line.text!r}")
    copies = len(set(placed.values())) + len(banked)
    note = f", {len(jobs) - copies} sharing an identical copy" if copies < len(jobs) else ""
    if banked or code_banked:
        used = bytes_needed([job for job in packed if job[1] not in banked])
        note += f", {in_bank} in the string bank"
        edit.log.append(f"dialogue: {len(jobs)} string(s){note}, {used} of {total} bytes used")
    else:
        edit.log.append(f"dialogue: {len(jobs)} string(s){note}, {needed} of {total} bytes used")


def _rect_pixels(patch: ImagePatch, rect: List[int]):
    """Yield (png row, png column, bitmap byte offset, nibble shift or None)."""
    rx, ry, rw, rh = rect
    for row in range(ry, ry + rh):
        for col in range(rx, rx + rw):
            x, y = patch.x + col, patch.y + row
            if patch.bpp == 8:
                yield row, col, patch.pixels + y * patch.stride + x, None
            else:
                yield row, col, patch.pixels + y * patch.stride + x // 2, 4 * (x & 1)


def apply_image(patch: ImagePatch, edit: FileEdit) -> None:
    where = f"{patch.source}: {patch.file} <- {patch.png.name}"
    width, height, pixels = png.read_indexed(patch.png)
    data = edit.data
    row_pixels = patch.stride * 8 // patch.bpp

    original = bytearray()
    for rect in patch.rects:
        rx, ry, rw, rh = rect
        if rx + rw > width or ry + rh > height or patch.x + rx + rw > row_pixels:
            raise ValueError(f"{where}: rect {rect} is out of bounds")
        for _, _, off, shift in _rect_pixels(patch, rect):
            original.append(data[off] if shift is None else (data[off] >> shift) & 15)
    crc = zlib.crc32(original)
    if crc != patch.original_crc32:
        raise ValueError(f"{where}: target pixels don't match the expected original "
                         f"(crc32 {crc:#010x}, expected {patch.original_crc32:#010x})")

    for rect in patch.rects:
        for row, col, off, shift in _rect_pixels(patch, rect):
            value = pixels[row * width + col]
            if shift is None:
                data[off] = value
            elif value > 15:
                raise ValueError(f"{where}: pixel ({col}, {row}) is index {value}; "
                                 "a 4bpp image only has indices 0-15")
            else:
                data[off] = (data[off] & ~(15 << shift)) | (value << shift)
    edit.log.append(f"{patch.pixels:#07x}: image {patch.png.name}")


def apply_bytes(patch: BytePatch, edit: FileEdit) -> None:
    where = f"{patch.source}: {patch.file} @ {patch.offset:#x}"
    end = patch.offset + len(patch.original)
    found = bytes(edit.data[patch.offset:end])
    if found != patch.original:
        raise ValueError(f"{where}: expected bytes {patch.original.hex()}, found {found.hex()}")
    edit.data[patch.offset:end] = patch.replacement
    edit.log.append(f"{patch.offset:#07x}: bytes {patch.original.hex()} -> {patch.replacement.hex()}"
                    + (f"  ({patch.comment})" if patch.comment else ""))


def _quiet(message: str) -> None:
    pass


def plan(track: Track, strings: List[StringPatch], images: List[ImagePatch],
         byte_patches: List[BytePatch] = (),
         dialogue: List[DialogueBlock] = (),
         grows: List[GrowPatch] = (),
         log: Callable[[str], None] = _quiet,
         progress: Callable[[str], None] = _quiet) -> List[FileEdit]:
    """Validate and apply every patch in memory, against the unmodified disc.

    `log` gets a line per stage; `progress` gets a short status for each
    dialogue block (the slow part), meant to be shown in place.
    """
    log("  Reading the disc's file list")
    files = list_files(track)
    check_disc(files, track)
    log("  Found Tokimeki Memorial: Forever with You (SLPM-86053)")

    edits: Dict[str, FileEdit] = {}

    def edit_for(path: str, source: str) -> FileEdit:
        if path not in edits:
            entry = files.get(path)
            if entry is None or entry.is_dir:
                raise ValueError(f"{source}: no file {path!r} on the disc")
            data = track.read_file(entry.lba, entry.size)
            edits[path] = FileEdit(entry, data, bytearray(data))
        return edits[path]

    pairs = font.PairEncoder()
    seg = segment.Segment()

    def original(path: str) -> bytes:
        if path in edits:
            return edits[path].original
        return track.read_file(files[path].lba, files[path].size)

    code_bank = CodeBank(seg, files, original, edit_for)
    if grows:
        log(f"  Growing {len(grows)} file(s)")
        mover = relocate.Mover(files, original, edit_for, track.sector_count)
        dirs: Dict[str, FileEdit] = {}
        for g in grows:
            mv = mover.grow(g)
            parent, at = relocate.find_record(original, files, g.file)
            if parent not in dirs:
                d = files[parent]
                raw = original(parent)
                dirs[parent] = edits[parent] = FileEdit(d, raw, bytearray(raw))
            relocate.set_record(dirs[parent].data, at, mv.new_lba, mv.sectors * DATA_SIZE)
            dirs[parent].log.append(f"{at:#x}: {g.file} -> LBA {mv.new_lba}, {mv.sectors} sector(s)")
    if strings:
        log(f"  Checking {len(strings)} menu and screen string(s)")
    for s in strings:
        try:
            apply_string(s, edit_for(s.file, s.source), pairs, code_bank)
        except ValueError as ex:
            if str(ex).startswith(s.source):
                raise
            raise ValueError(f"{s.source}: {s.file} @ {s.offset:#x}: {ex} (text: {s.text!r})") from None
    if images:
        log(f"  Checking {len(images)} image(s)")
    for i in images:
        apply_image(i, edit_for(i.file, i.source))
    if byte_patches:
        log(f"  Checking {len(byte_patches)} code and data patch(es)")
    for b in byte_patches:
        apply_bytes(b, edit_for(b.file, b.source))
    if dialogue:
        lines = sum(1 for d in dialogue for x in d.lines if x.text)
        log(f"  Repacking {lines} dialogue line(s) in {len(dialogue)} block(s)")
    for n, d in enumerate(dialogue, 1):
        progress(f"[{n}/{len(dialogue)}] {d.file} ({d.source})")
        apply_dialogue(d, edit_for(d.file, d.source), pairs, bank=seg, code_bank=code_bank)

    if pairs.used or seg.payload:
        log("  Installing the English text renderer and the extension segment")
        exe = edit_for(font.EXE, "renderer")
        exe.log.extend(renderer.install(exe.data, seg))
        image = seg.image()
        entry = segment.entry(len(image))
        original = track.read_file(entry.lba, entry.size)
        if any(original):
            raise ValueError(f"{segment.PATH}: the sectors aren't empty; is this the "
                             "PlayStation the Best (SLPM-86053) disc image?")
        edits[segment.PATH] = FileEdit(entry, original, bytearray(image))
        edits[segment.PATH].log.append(
            f"extension segment: {len(seg.payload)} of {segment.CAPACITY} bytes "
            f"({seg.bank_strings} bank string(s), {seg.bank_bytes} bytes), "
            f"{len(image) // segment.SECTOR} sector(s)")

    for path, edit in edits.items():
        if has_checksum(edit.original):
            if edit.data[-4:] != edit.original[-4:]:
                raise ValueError(f"{path}: a patch overwrote the file's checksum trailer")
            fix_checksum(edit.data)
            edit.log.append("checksum updated")
    log(f"  All checks passed: {len(edits)} file(s) to rewrite")
    return list(edits.values())


def apply(track: Track, edits: List[FileEdit], log=print, verbose: bool = True) -> None:
    """Write the planned edits. Without `verbose`, each file's per-string
    lines (those starting with an offset) are summed up as a count."""
    for n, edit in enumerate(edits, 1):
        if edit.moved_to is not None:
            count = len(edit.data) // DATA_SIZE
            sectors = track.write_sectors(edit.moved_to, bytes(edit.data), relocate.subheaders(count))
        else:
            sectors = track.write_file(edit.entry.lba, edit.original, bytes(edit.data))
        if verbose:
            log(f"  {edit.entry.path} ({sectors} sector(s))")
            for line in edit.log:
                log(f"    {line}")
            continue
        changes = sum(1 for line in edit.log if line.startswith("0x"))
        details = [f"{changes} change(s)"] if changes else []
        blocks = [line for line in edit.log if line.startswith("dialogue:")]
        if len(blocks) > 1:
            details.append(f"{len(blocks)} dialogue blocks repacked")
        details.extend(blocks[:len(blocks) == 1])
        if any(line.startswith("renderer hook") for line in edit.log):
            details.append("English text renderer installed")
        if edit.entry.path == segment.PATH:
            details.extend(line for line in edit.log if line.startswith("extension segment"))
        if "checksum updated" in edit.log:
            details.append("checksum updated")
        log(f"  [{n}/{len(edits)}] {edit.entry.path} ({sectors} sector(s)): " + "; ".join(details))
