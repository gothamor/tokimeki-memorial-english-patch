"""Find and rewrite the code that builds a string's address (MIPS I).

The game's code reaches many strings only through a `lui` + `addiu`/`ori`
pair (or `lui` + a load or store at the low half) that builds the address
in a register. To move such a string (to the extension segment's bank,
segment.py), both instructions get the new address. That is only safe when
the `lui` serves this one address: compilers share one `lui` between
nearby addresses and keep it in a register across branches. So each `lui`
is followed forward along every path (both sides of a branch, over calls
for callee-saved registers) until its register is overwritten or dies, and
a reference is accepted only when

  - the `lui` isn't in a branch delay slot;
  - its register is read exactly once on all those paths, by the
    instruction that adds the string's low half;
  - no path ends in a computed jump, a return of the register, or runs
    longer than LIMIT instructions while the register is live;
  - nothing outside those paths branches into them.

A `lui` that is ours but fails a test is reported as unsafe, and the
patcher refuses to move the string.
"""

from __future__ import annotations

import struct
from dataclasses import dataclass, field
from typing import Dict, List, Optional, Set, Tuple

ADDIU, ORI, LUI = 0x09, 0x0D, 0x0F
LOADS = (0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26)
STORES = (0x28, 0x29, 0x2A, 0x2B, 0x2E)
CALLEE_SAVED = set(range(16, 24)) | {28, 29, 30}   # s0-s7, gp, sp, fp
LIMIT = 512
# BIOS A-function trampolines in SLPM_86.053 (game-internals §6e): a string
# passed as their source (a1) is copied into a buffer of the caller's.
COPIERS = {0x800AE0F0: "strcpy", 0x800AE100: "strcat", 0x800AE110: "strncat",
           0x800AE090: "strncpy", 0x800AE0A0: "memcpy"}


@dataclass
class Ref:
    lui: int        # word index of the lui
    use: int        # word index of the instruction that adds the low half
    kind: str       # "addiu", "ori" or "mem" (a load/store at the address)
    call: str = ""  # the first call the address reaches ("" if none was seen)
    copied: str = ""    # strcpy/strcat/... if the address is that call's source
    indexed: bool = False   # added to a register (like a table base)


@dataclass
class Unsafe:
    lui: int
    reason: str


@dataclass
class _Flow:
    reads: List[int] = field(default_factory=list)
    problem: Optional[str] = None
    entered: bool = False


def _regs(w: int) -> Tuple[Set[int], Set[int], str]:
    """(registers read, registers written, control) of one instruction.

    control: "" none, "cond" conditional branch, "jump" j, "jr" jr,
    "call" jal/jalr/bltzal/bgezal.
    """
    op, rs, rt, rd = w >> 26, (w >> 21) & 31, (w >> 16) & 31, (w >> 11) & 31
    fn = w & 63
    if op == 0:
        if fn in (0x00, 0x02, 0x03):
            return {rt}, {rd}, ""
        if fn in (0x04, 0x06, 0x07):
            return {rs, rt}, {rd}, ""
        if fn == 0x08:
            return {rs}, set(), "jr"
        if fn == 0x09:
            return {rs}, {rd}, "call"
        if fn in (0x0C, 0x0D):
            return set(), set(), ""
        if fn in (0x10, 0x12):
            return set(), {rd}, ""
        if fn in (0x11, 0x13):
            return {rs}, set(), ""
        if fn in (0x18, 0x19, 0x1A, 0x1B):
            return {rs, rt}, set(), ""
        return {rs, rt}, {rd}, ""
    if op == 1:
        if rt & 0x10:
            return {rs}, {31}, "call"
        return {rs}, set(), "cond"
    if op == 2:
        return set(), set(), "jump"
    if op == 3:
        return set(), {31}, "call"
    if op in (4, 5):
        return {rs, rt}, set(), "cond"
    if op in (6, 7):
        return {rs}, set(), "cond"
    if 8 <= op <= 14:
        return {rs}, {rt}, ""
    if op == LUI:
        return set(), {rt}, ""
    if op in (16, 17, 18, 19):          # coprocessors
        if rs in (0, 2):                # mfc / cfc
            return set(), {rt}, ""
        if rs in (4, 6):                # mtc / ctc
            return {rt}, set(), ""
        if rs == 8:                     # bc
            return set(), set(), "cond"
        return set(), set(), ""
    if op in LOADS:
        return ({rs, rt} if op in (0x22, 0x26) else {rs}), {rt}, ""
    if op in STORES:
        return {rs, rt}, set(), ""
    if op in (0x30, 0x31, 0x32, 0x33, 0x38, 0x39, 0x3A, 0x3B):
        return {rs}, set(), ""
    return set(), set(), ""


class CodeIndex:
    """A file's code (loaded at `base`), indexed once for address searches."""

    def __init__(self, data: bytes, base: int):
        self.base = base
        self.words = struct.unpack_from(f"<{len(data) // 4}I", data)
        n = len(self.words)
        self.lui: Dict[int, List[int]] = {}
        self.sources: Dict[int, Set[int]] = {}      # branch target -> sources
        for i, w in enumerate(self.words):
            op = w >> 26
            if op == LUI:
                self.lui.setdefault(w & 0xFFFF, []).append(i)
            t = self._target(i, w)
            if t is not None and 0 <= t < n:
                self.sources.setdefault(t, set()).add(i)
        self._flows: Dict[int, _Flow] = {}

    def _target(self, i: int, w: int) -> Optional[int]:
        op = w >> 26
        if op in (1, 4, 5, 6, 7) or (op in (16, 17, 18, 19) and (w >> 21) & 31 == 8):
            off = w & 0xFFFF
            return i + 1 + (off - 0x10000 if off & 0x8000 else off)
        if op in (2, 3):
            addr = (self.base & 0xF0000000) | ((w & 0x3FFFFFF) << 2)
            return (addr - self.base) // 4
        return None

    def _flow(self, i: int) -> _Flow:
        """Every read of the lui's register along every path, while it lives."""
        if i in self._flows:
            return self._flows[i]
        flow = _Flow()
        self._flows[i] = flow
        words, n = self.words, len(self.words)
        reg = (words[i] >> 16) & 31
        stack, steps = [i + 1], 0
        before = _regs(words[i - 1])[2] if i else ""
        if before:                  # in a delay slot: it continues where the branch goes
            if before == "cond":
                stack = [i + 1, self._target(i - 1, words[i - 1])]
            elif before == "jump":
                stack = [self._target(i - 1, words[i - 1])]
            else:
                flow.problem = "the lui is in the delay slot of a call or return"
        visited: Set[int] = set()

        def step(j: int) -> bool:
            """Note one instruction; True if the register is overwritten."""
            visited.add(j)
            reads, writes, _ = _regs(words[j])
            if reg in reads:
                flow.reads.append(j)
            return reg in writes

        def trouble(reason: str) -> None:
            flow.problem = flow.problem or reason

        while stack:
            j = stack.pop()
            while True:
                if j in visited:
                    break
                if j >= n or j < 0:
                    trouble("a path leaves the file")
                    break
                steps += 1
                if steps > LIMIT:
                    trouble(f"the register lives over {LIMIT} instructions")
                    break
                ctl = _regs(words[j])[2]
                if step(j):
                    break
                if not ctl:
                    j += 1
                    continue
                k = j + 1                       # the delay slot runs first
                if k >= n:
                    trouble("a path leaves the file")
                    break
                if step(k):
                    break
                if ctl == "call":
                    if reg not in CALLEE_SAVED:
                        break                   # dead after a call
                    j = k + 1
                elif ctl == "cond":
                    stack.append(self._target(j, words[j]))
                    j = k + 1
                elif ctl == "jump":
                    j = self._target(j, words[j])
                else:                           # jr
                    # A return ends every caller-saved value but v0, the
                    # result; any other jr (a switch) could go anywhere.
                    if reg == 2 or (words[j] >> 21) & 31 != 31:
                        trouble("the register is live at a computed jump or a return in v0")
                    break
        for j in visited:
            # (the branch a delay-slot lui belongs to is part of its own flow)
            if any(src not in visited and src not in (i, i - 1) for src in self.sources.get(j, ())):
                flow.entered = True
                break
        return flow

    @staticmethod
    def _kind(w: int, reg: int, lo: int, hi: int, hi_signed: int, hi_plain: int) -> Optional[str]:
        op, rs = w >> 26, (w >> 21) & 31
        if rs != reg or (w & 0xFFFF) != lo:
            return None
        if op == ADDIU and hi == hi_signed:
            return "addiu"
        if op == ORI and hi == hi_plain:
            return "ori"
        if (op in LOADS or op in STORES) and hi == hi_signed:
            return "mem"
        return None

    def references(self, addr: int) -> Tuple[List[Ref], List[Unsafe]]:
        """Every `lui` pair that builds `addr`: the safe ones and the others."""
        lo = addr & 0xFFFF
        hi_signed = ((addr + 0x8000) >> 16) & 0xFFFF
        hi_plain = (addr >> 16) & 0xFFFF
        refs, unsafe = [], []
        for i in sorted(set(self.lui.get(hi_signed, ())) | set(self.lui.get(hi_plain, ()))):
            w = self.words[i]
            reg, hi = (w >> 16) & 31, w & 0xFFFF
            if reg == 0:
                continue
            flow = self._flow(i)
            ours = [(j, k) for j in flow.reads
                    for k in [self._kind(self.words[j], reg, lo, hi, hi_signed, hi_plain)] if k]
            if not ours:
                if flow.problem and not flow.reads:
                    # Can't tell where the value goes: it might be ours.
                    unsafe.append(Unsafe(i, flow.problem + " (no read of it found)"))
                continue
            if flow.problem:
                unsafe.append(Unsafe(i, flow.problem))
            elif len(set(flow.reads)) != 1:
                unsafe.append(Unsafe(i, f"the lui is shared ({len(set(flow.reads))} reads)"))
            elif flow.entered:
                unsafe.append(Unsafe(i, "other code branches into the lui's paths"))
            else:
                ref = Ref(i, ours[0][0], ours[0][1])
                if ref.kind != "mem":
                    self._consumer(ref)
                refs.append(ref)
        return refs, unsafe

    def _consumer(self, ref: Ref) -> None:
        """Follow the built address (straight-line) to the first call."""
        words, n = self.words, len(self.words)
        use = words[ref.use]
        held = {(use >> 16) & 31}

        def at_call(j: int) -> None:
            target = (self.base & 0xF0000000) | ((words[j] & 0x3FFFFFF) << 2)
            ref.call = COPIERS.get(target, f"{target:#010x}") if words[j] >> 26 == 3 else "jalr"
            if words[j] >> 26 == 3 and target in COPIERS and 5 in held:
                ref.copied = COPIERS[target]

        if ref.use and _regs(words[ref.use - 1])[2] == "call":
            at_call(ref.use - 1)            # the use is a call's delay slot
            return

        def note(w: int) -> bool:
            """Track one instruction; False once nothing holds the address."""
            op, rs, rt, rd, fn = w >> 26, (w >> 21) & 31, (w >> 16) & 31, (w >> 11) & 31, w & 63
            reads, writes, _ = _regs(w)
            if op == 0 and fn in (0x21, 0x23) and rs and rt and (reads & held):
                ref.indexed = True
            copy = op == 0 and fn in (0x21, 0x25) and 0 in (rs, rt) and ({rs, rt} - {0}) <= held                 and ({rs, rt} - {0})
            held.difference_update(writes)
            if copy:
                held.add(rd)
            return bool(held)

        j = ref.use + 1
        while j < min(n, ref.use + 48):
            w = words[j]
            ctl = _regs(w)[2]
            if not note(w):
                return
            if ctl:
                if j + 1 < n and not note(words[j + 1]) and ctl != "call":
                    return
                if ctl == "call":
                    at_call(j)
                return
            j += 1


def repoint(data: bytearray, ref: Ref, addr: int) -> None:
    """Make a reference build `addr` instead."""
    lui = struct.unpack_from("<I", data, 4 * ref.lui)[0]
    use = struct.unpack_from("<I", data, 4 * ref.use)[0]
    hi = (addr >> 16) & 0xFFFF if ref.kind == "ori" else ((addr + 0x8000) >> 16) & 0xFFFF
    struct.pack_into("<I", data, 4 * ref.lui, (lui & 0xFFFF0000) | hi)
    struct.pack_into("<I", data, 4 * ref.use, (use & 0xFFFF0000) | (addr & 0xFFFF))
