"""Run the patched text path in a MIPS interpreter and check every sprite.

Usage:  python tools/check_renderer.py [--quick]

Loads extracted/SLPM_86.053, installs the renderer hook (tokipatch/
renderer.py) into it, puts the extension segment (its font) in RAM as the
loader would, then runs the game's own layout_string (0x8004F268)
on test strings, through the real render_glyph and glyph expander. The GPU
upload (0x8004435C) and DrawSync (0x8009C674) are stubbed: each upload's 16x12
4bpp sprite is recorded. Every sprite must equal what tokipatch/vwf.py says
the hook draws:
  - outside dialogue (add_text called from anywhere else): Japanese exactly
    as the game draws it, monospaced pairs at both 14 and 16 px advances;
  - in dialogue (add_text called from the dialogue code): runs of English,
    with Japanese inside them, laid out proportionally, one 14 px slice per
    code; 0x8140 and Japanese outside a run as the game draws them.
It also checks that layout_string returns one glyph per code.

Run it after any change to the hook or the fonts. It models the R3000 load
delay slot; it doesn't replace a check in the emulator.
"""

from __future__ import annotations

import random
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
from tokipatch import font, grammar, labels, pairfont, renderer, segment, vwf  # noqa: E402

EXE_BASE = 0x80040800
LAYOUT_STRING = 0x8004F268
LOAD_IMAGE = 0x8004435C
DRAW_SYNC = 0x8009C674
ERROR_ROUTINE = 0x800AE0B0
SLOT_COUNTER = 0x800B3F62
STRING_AT = 0x80190000
STACK_TOP = 0x801FF000
RETURN_STOP = 0x80000000
DIALOGUE_CALLER = 0x80081508      # just after a jal add_text in the renderer
MENU_CALLER = 0x80050DA8          # just after a jal add_text in a message helper


class Memory:
    def __init__(self, exe: bytes):
        self.ram = bytearray(0x200000)
        self.ram[EXE_BASE - 0x80000000:EXE_BASE - 0x80000000 + len(exe)] = exe

    def _o(self, a: int) -> int:
        o = (a & 0x1FFFFFFF)
        if o >= len(self.ram):
            raise IndexError(f"address {a:#010x} out of RAM")
        return o

    def read(self, a: int, n: int) -> int:
        o = self._o(a)
        return int.from_bytes(self.ram[o:o + n], "little")

    def write(self, a: int, n: int, v: int) -> None:
        o = self._o(a)
        self.ram[o:o + n] = (v & ((1 << (8 * n)) - 1)).to_bytes(n, "little")


def s32(v: int) -> int:
    return v - (1 << 32) if v & 0x80000000 else v


class Cpu:
    def __init__(self, mem: Memory):
        self.mem = mem
        self.r = [0] * 32
        self.hi = self.lo = 0
        self.steps = 0

    def run(self, pc: int, stubs: dict, stop: int, limit: int = 20_000_000) -> None:
        r, m = self.r, self.mem
        npc, pending = pc + 4, None
        while True:
            if pc == stop:
                if pending:
                    r[pending[0]] = pending[1]
                return
            if pc in stubs:                  # a stubbed function: call it, return to ra
                stubs[pc](self)
                pc, npc = r[31], r[31] + 4
                continue
            self.steps += 1
            if self.steps > limit:
                raise RuntimeError("too many steps")
            w = m.read(pc, 4)
            op, rs, rt, rd = w >> 26, (w >> 21) & 31, (w >> 16) & 31, (w >> 11) & 31
            sa, fn, imm = (w >> 6) & 31, w & 63, w & 0xFFFF
            simm = imm - 0x10000 if imm & 0x8000 else imm
            target, load = None, None
            a, b = r[rs], r[rt]
            if op == 0:
                if fn == 0x00: r[rd] = (b << sa) & 0xFFFFFFFF
                elif fn == 0x02: r[rd] = b >> sa
                elif fn == 0x03: r[rd] = (s32(b) >> sa) & 0xFFFFFFFF
                elif fn == 0x04: r[rd] = (b << (a & 31)) & 0xFFFFFFFF
                elif fn == 0x06: r[rd] = b >> (a & 31)
                elif fn == 0x07: r[rd] = (s32(b) >> (a & 31)) & 0xFFFFFFFF
                elif fn == 0x08: target = a
                elif fn == 0x09: r[rd] = npc + 4; target = a
                elif fn == 0x10: r[rd] = self.hi
                elif fn == 0x12: r[rd] = self.lo
                elif fn == 0x18:
                    p = s32(a) * s32(b); self.lo, self.hi = p & 0xFFFFFFFF, (p >> 32) & 0xFFFFFFFF
                elif fn == 0x19:
                    p = a * b; self.lo, self.hi = p & 0xFFFFFFFF, p >> 32
                elif fn == 0x1B:
                    if b: self.lo, self.hi = a // b, a % b
                elif fn in (0x20, 0x21): r[rd] = (a + b) & 0xFFFFFFFF
                elif fn in (0x22, 0x23): r[rd] = (a - b) & 0xFFFFFFFF
                elif fn == 0x24: r[rd] = a & b
                elif fn == 0x25: r[rd] = a | b
                elif fn == 0x26: r[rd] = a ^ b
                elif fn == 0x27: r[rd] = ~(a | b) & 0xFFFFFFFF
                elif fn == 0x2A: r[rd] = int(s32(a) < s32(b))
                elif fn == 0x2B: r[rd] = int(a < b)
                else: raise NotImplementedError(f"{pc:08x}: {w:08x}")
            elif op == 1:
                cond = s32(a) < 0 if rt in (0, 0x10) else s32(a) >= 0
                if rt & 0x10:
                    r[31] = npc + 4
                if cond:
                    target = (npc + (simm << 2)) & 0xFFFFFFFF
            elif op in (2, 3):
                target = (npc & 0xF0000000) | ((w & 0x3FFFFFF) << 2)
                if op == 3:
                    r[31] = npc + 4
            elif op in (4, 5, 6, 7):
                cond = {4: a == b, 5: a != b, 6: s32(a) <= 0, 7: s32(a) > 0}[op]
                if cond:
                    target = (npc + (simm << 2)) & 0xFFFFFFFF
            elif op in (8, 9): r[rt] = (a + simm) & 0xFFFFFFFF
            elif op == 0x0A: r[rt] = int(s32(a) < simm)
            elif op == 0x0B: r[rt] = int(a < (simm & 0xFFFFFFFF))
            elif op == 0x0C: r[rt] = a & imm
            elif op == 0x0D: r[rt] = a | imm
            elif op == 0x0E: r[rt] = a ^ imm
            elif op == 0x0F: r[rt] = imm << 16
            elif op in (0x20, 0x21, 0x23, 0x24, 0x25):
                addr = (a + simm) & 0xFFFFFFFF
                n = {0x20: 1, 0x24: 1, 0x21: 2, 0x25: 2, 0x23: 4}[op]
                v = m.read(addr, n)
                if op == 0x20 and v & 0x80: v |= 0xFFFFFF00
                if op == 0x21 and v & 0x8000: v |= 0xFFFF0000
                load = (rt, v)
            elif op in (0x28, 0x29, 0x2B):
                m.write((a + simm) & 0xFFFFFFFF, {0x28: 1, 0x29: 2, 0x2B: 4}[op], b)
            else:
                raise NotImplementedError(f"{pc:08x}: {w:08x}")
            r[0] = 0
            if pending:                      # a load lands one instruction late
                r[pending[0]] = pending[1]
            pending = load if load and load[0] else None
            r[0] = 0
            pc, npc = npc, target if target is not None else npc + 4


class Machine:
    def __init__(self):
        exe = bytearray((ROOT / "extracted" / "SLPM_86.053").read_bytes())
        self.original = bytes(exe)
        seg = segment.Segment()
        self.install_log = renderer.install(exe, seg)
        self.exe = bytes(exe)
        self.mem = Memory(bytes(exe))
        image = seg.image()
        o = self.mem._o(segment.ADDR)
        self.mem.ram[o:o + len(image)] = image
        self.uploads = []

        def load_image(cpu):
            ptr = self.mem.read(cpu.r[29] + 0x10, 4)
            o = self.mem._o(ptr)
            self.uploads.append(bytes(self.mem.ram[o:o + vwf.SLICE_BYTES]))

        def error(cpu):
            raise AssertionError("layout_string reported an invalid code")

        self.stubs = {LOAD_IMAGE: load_image, DRAW_SYNC: lambda cpu: None, ERROR_ROUTINE: error}

    def layout(self, data: bytes, caller: int, advance: int = 14):
        """Run layout_string(data) as if add_text was called from `caller`."""
        self.uploads = []
        o = self.mem._o(STRING_AT)
        self.mem.ram[o:o + len(data) + 2] = data + b"\0\0"
        self.mem.write(SLOT_COUNTER, 2, 0)
        self.mem.write(renderer.GLYPH_ADVANCE, 1, advance)
        cpu = Cpu(self.mem)
        sp = STACK_TOP
        self.mem.write(sp + 0x14, 4, caller)     # add_text's saved ra (frame 0x28)
        cpu.r[29] = sp
        cpu.r[4] = STRING_AT
        cpu.r[31] = RETURN_STOP
        cpu.run(LAYOUT_STRING, self.stubs, RETURN_STOP)
        return cpu.r[2], list(self.uploads), cpu.steps

    def kanji_rows(self, code: int):
        off = font.glyph_offset(self.original, code)
        return vwf.glyph_rows_from_font(self.original[off:off + 18])

    def game_sprite(self, code: int) -> bytes:
        out = bytearray(vwf.SLICE_BYTES)
        vwf._plot(out, 0, 0, self.kanji_rows(code))
        return bytes(out)


def expected(machine: Machine, data: bytes, dialogue: bool, advance: int = 14):
    """The sprites layout_string should upload for `data` (the spec)."""
    codes = [(data[i], data[i + 1]) for i in range(0, len(data) - 1, 2)]
    out, i = [], 0
    while i < len(codes):
        hi, lo = codes[i]
        code = hi << 8 | lo
        if hi >= 0xA0 and dialogue:
            j = i
            while j < len(codes):
                h, l = codes[j]
                c = h << 8 | l
                if not (h >= 0xA0 or vwf.BLANK_CODE < c < vwf.KANJI_END):
                    break
                j += 1
            out += vwf.render_run(data, 2 * i, j - i, machine.kanji_rows)
            i = j
        elif hi >= 0xA0:
            out.append(vwf.render_pair(hi, lo, advance))
            i += 1
        elif vwf.BLANK_CODE <= code < vwf.KANJI_END:
            out.append(machine.game_sprite(code))
            i += 1
        else:
            i += 1                       # no glyph: the game draws nothing
    return out


def encode(text: str) -> bytes:
    """English with Japanese mixed in, as the patcher writes it."""
    out, run = bytearray(), []

    def flush():
        if run:
            s = "".join(run)
            if len(s) % 2:
                s += vwf.PAD
            out.extend(pairfont.code(c) | 0x80 for c in s)
            run.clear()

    for ch in text:
        if pairfont.english(ch):
            run.append(ch)
        else:
            flush()
            out.extend(ch.encode("shift_jis"))
    flush()
    return bytes(out)


SAMPLES = [
    "Hey, she just looked at you!",
    "I'm so glad we came here today.",
    "Mmm... What should I do this week?",
    "Oh, まさ君! So you were invited too.",
    "Wait‥ Really?",
    "Wait— I— I mean——no.",          # the long dash (pairfont.STAND_INS)
    "—まさ君—", "a—", "—",
    "  Yes.....    button",
    "Illicit lilliputian 1111 mmmm WWWW",
    "a", "ab", "abc", "x‥y", "『Go with Yuina』",
    "The quick brown fox jumps over the lazy dog. 0123456789",
    "(Is it really OK to say that...?)",
    "Kirameki High's 100th anniversary & festival!",
    "ゆうこ",                       # Japanese only: never proportional
    "Ok　then",                     # ideographic space ends the run
]


def check_loader(m: Machine) -> None:
    """The segment loader (segment.LOADER_SOURCE): a good segment calls the
    flush; a damaged or missing one starts its read and sets the loader
    state back to 1."""
    seg_check = int.from_bytes(m.exe[segment.LOADER_SITE - renderer.EXE_RAM_BASE:][:4], "little")
    seg_check = 0x80000000 | ((seg_check & 0x3FFFFFF) << 2)
    o = m.mem._o(segment.ADDR)
    good = bytes(m.mem.ram[o:o + segment.END - segment.ADDR])

    def run():
        calls = []
        stubs = {segment.READ: lambda cpu: calls.append(("read", cpu.r[4], cpu.r[5], cpu.r[6])),
                 segment.FLUSH: lambda cpu: calls.append(("flush",))}
        m.mem.write(segment.LOADER_STATE, 1, 3)
        cpu = Cpu(m.mem)
        cpu.r[29] = STACK_TOP
        cpu.r[31] = RETURN_STOP
        cpu.run(seg_check, stubs, RETURN_STOP)
        assert cpu.r[29] == STACK_TOP, "the loader doesn't restore sp"
        return calls, m.mem.read(segment.LOADER_STATE, 1)

    sectors = m.mem.read(segment.ADDR + 4, 4) * 4 + segment.HEADER
    sectors = -(-sectors // segment.SECTOR)
    read = [("read", sectors, segment.ADDR, segment.LBA)]
    assert run() == ([("flush",)], 3), "a good segment isn't accepted"
    for damage in (segment.HEADER + 5, 0, 4, 8):      # payload, magic, size, sum
        m.mem.ram[o + damage] ^= 0x40
        assert run() == (read, 1), f"damage at +{damage} isn't noticed"
        m.mem.ram[o:o + len(good)] = good
    m.mem.ram[o:o + len(good)] = bytes(len(good))
    assert run() == (read, 1), "an empty segment isn't loaded"
    m.mem.ram[o:o + len(good)] = good


def check_grammar(m: Machine, cases: int) -> int:
    """The strcat wrapper (grammar.STRCAT_SOURCE): BIOS strcat, then the
    reorder, compared with grammar.reorder on random assembled sentences."""
    o = m.mem._o(grammar.STRCAT)
    hook = int.from_bytes(m.mem.ram[o:o + 4], "little")
    hook = 0x80000000 | ((hook & 0x3FFFFFF) << 2)
    DEST, SRC = 0x80190000, 0x80191000

    def bios(cpu):                       # A(0x15) strcat
        assert cpu.r[9] == 0x15, "the wrapper didn't ask for strcat"
        d, s_ = cpu.r[4], cpu.r[5]
        do, so = m.mem._o(d), m.mem._o(s_)
        end = m.mem.ram.index(0, do)
        src = bytes(m.mem.ram[so:m.mem.ram.index(0, so) + 1])
        m.mem.ram[end:end + len(src)] = src
        cpu.r[2] = d

    rnd = random.Random(5)
    text = lambda: bytes(rnd.choice(b"ABCDEFabcdef ") | 0x80 for _ in range(rnd.randint(0, 6)))
    for case in range(cases):
        pieces = [text() for _ in range(rnd.randint(1, 6))]
        head = bytes([grammar.SEPARATOR]).join(pieces)
        order = rnd.sample(range(len(pieces) + 2), rnd.randint(0, len(pieces) + 2))
        tmpl = b"".join(text() + bytes([grammar.PIECE + k]) for k in order) + text()
        src = bytes([grammar.SEPARATOR, grammar.TEMPLATE]) + tmpl
        if case % 7 == 0:
            src = text()                # an ordinary strcat
        if case % 11 == 0:
            head = (head + bytes([0xC1])) * (300 // (len(head) + 1) + 1)   # over 255: left alone
        dest = head
        do, so = m.mem._o(DEST), m.mem._o(SRC)
        m.mem.ram[do:do + 0x800] = bytes(0x800)
        m.mem.ram[so:so + 0x200] = bytes(0x200)
        m.mem.ram[do:do + len(dest)] = dest
        m.mem.ram[so:so + len(src)] = src
        cpu = Cpu(m.mem)
        cpu.r[29], cpu.r[31], cpu.r[4], cpu.r[5] = STACK_TOP, RETURN_STOP, DEST, SRC
        cpu.run(hook, {0xA0: bios}, RETURN_STOP)
        got = bytes(m.mem.ram[do:m.mem.ram.index(0, do)])
        want = grammar.reorder(dest + src) if grammar.is_template(src) else dest + src
        assert got == want, f"case {case}: {got[:80]!r} != {want[:80]!r}"
        assert cpu.r[2] == DEST and cpu.r[29] == STACK_TOP, f"case {case}: v0/sp"
    return cases


LABELS = ["Fujisaki", "Kisaragi", "Himoo", "Katagiri", "Nijino", "Koshiki", "Kiyokawa",
          "Kagami", "Asahina", "Mikihara", "Saotome", "Tatebayashi", "Ijuin", "Yoshio",
          "Sotoi", "Yumi", "Girl", "Guard", "Mom", "Mio", "Yuina", "???", "Capt", "Tchr"]


def check_labels(m: Machine, cases: int) -> int:
    """label_x (labels.LABEL_SOURCE) against labels.label_x, on the family
    names and other labels (each must end its ink at labels.RIGHT), the
    player's Japanese name and random mixes; and the ten sites in speak
    call it."""
    helper = renderer.build(0, 1)[2]["symbols"]["label_x"]
    rnd = random.Random(3)
    tests = [labels.encode(n) + b" " for n in LABELS]
    tests += [bytes.fromhex("82dc20"), bytes.fromhex("82dc82dc82dc20"), b"", b" "]
    letters = [bytes([b]) for b in range(0xA0, 0x100)]
    for _ in range(cases):
        tests.append(b"".join(rnd.choice(letters + [bytes.fromhex("82a0"), bytes.fromhex("8140")])
                              for _ in range(rnd.randint(0, 12))) + b" ")
    for data in tests:
        o = m.mem._o(STRING_AT)
        m.mem.ram[o:o + len(data) + 1] = data + b"\0"
        cpu = Cpu(m.mem)
        cpu.r[29], cpu.r[31], cpu.r[4] = STACK_TOP, RETURN_STOP, STRING_AT
        cpu.run(helper, {}, RETURN_STOP)
        got, want = s32(cpu.r[2]), labels.label_x(data)
        assert got == want, f"label_x({data.hex()}) = {got}, expected {want}"
        assert cpu.r[29] == STACK_TOP, "label_x moved sp"
    for name in LABELS:
        end = labels.label_x(labels.encode(name)) + vwf.text_width(name)
        assert end == labels.RIGHT, f"label {name!r} ends at {end}, not {labels.RIGHT}"
    jal = 0x0C000000 | (helper & 0x3FFFFFF) >> 2
    for kind, call, formula in labels.SITES:
        at = call if kind == "literal" else formula[0][0]
        assert m.mem.read(at, 4) == jal, f"{at:#010x} doesn't call label_x"
    return len(tests)


def main() -> int:
    quick = "--quick" in sys.argv
    m = Machine()
    check_loader(m)
    print(f"ok: speaker label x, {check_labels(m, 30 if quick else 300)} labels")
    print(f"ok: strcat reorder, {check_grammar(m, 60 if quick else 600)} cases")
    chars = [pairfont.char(c) for c in range(0x20, 0x7F) if pairfont.supported(pairfont.char(c))]
    rnd = random.Random(1)
    samples = list(SAMPLES)
    # Every letter in both halves of a pair, and every pair boundary column.
    samples.append("".join(chars))
    samples.append(" " + "".join(chars))
    for _ in range(10 if quick else 120):
        n = rnd.randint(1, 40)
        pool = chars + [" "] * 8 + ["‥", "ま", "君", "。", "！"]
        samples.append("".join(rnd.choice(pool) for _ in range(n)))
    steps = 0
    for text in samples:
        data = encode(text)
        for caller, advance in ((DIALOGUE_CALLER, 14), (MENU_CALLER, 14), (MENU_CALLER, 16)):
            dialogue = caller == DIALOGUE_CALLER
            count, uploads, n = m.layout(data, caller, advance)
            steps += n
            want = expected(m, data, dialogue, advance)
            where = f"{'dialogue' if dialogue else 'menu'} {advance}px {text!r}"
            assert count == len(uploads), f"{where}: returned {count}, uploaded {len(uploads)}"
            assert len(uploads) == len(want), f"{where}: {len(uploads)} sprites, expected {len(want)}"
            for k, (got, exp) in enumerate(zip(uploads, want)):
                assert got == exp, f"{where}: sprite {k} differs\n{show(got)}\nexpected\n{show(exp)}"
    print("ok: segment loader (good, damaged, empty)")
    print(m.install_log[-1])
    print(f"ok: {len(samples)} strings x 3 contexts, {steps} instructions run")
    return 0


def show(sprite: bytes) -> str:
    rows = []
    for y in range(12):
        row = ""
        for x in range(16):
            v = sprite[y * 8 + x // 2] >> (4 * (x & 1)) & 15
            row += "#" if v else "."
        rows.append(row)
    return "\n".join(rows)


if __name__ == "__main__":
    sys.exit(main())
