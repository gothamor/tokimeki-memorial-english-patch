"""R3000 instruction decoding for the native-port analysis tools.

`decode(word, addr)` returns an `Insn` with the fields, a mnemonic, the
registers read and written, and the control flow and memory facts the
analysis needs. Only the instructions the R3000 has are known (plus COP0
and COP2 moves/commands); anything else decodes as `kind="invalid"`.

This is the Python reference for the Jai recompiler's decoder
(native/src/recomp/, docs/native-port.md); keep the two in step.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import FrozenSet, Optional

REG_NAMES = (
    "zero", "at", "v0", "v1", "a0", "a1", "a2", "a3",
    "t0", "t1", "t2", "t3", "t4", "t5", "t6", "t7",
    "s0", "s1", "s2", "s3", "s4", "s5", "s6", "s7",
    "t8", "t9", "k0", "k1", "gp", "sp", "fp", "ra",
)
RA, SP, ZERO = 31, 29, 0

# Pseudo register numbers for hi/lo in reads/writes sets.
HI, LO = 32, 33

_LOADS = {0x20: ("lb", 1, True), 0x21: ("lh", 2, True), 0x22: ("lwl", 4, False),
          0x23: ("lw", 4, False), 0x24: ("lbu", 1, False), 0x25: ("lhu", 2, False),
          0x26: ("lwr", 4, False)}
_STORES = {0x28: ("sb", 1), 0x29: ("sh", 2), 0x2A: ("swl", 4), 0x2B: ("sw", 4),
           0x2E: ("swr", 4)}
_IMM_ALU = {0x08: "addi", 0x09: "addiu", 0x0A: "slti", 0x0B: "sltiu",
            0x0C: "andi", 0x0D: "ori", 0x0E: "xori"}
_SPECIAL = {
    0x00: "sll", 0x02: "srl", 0x03: "sra", 0x04: "sllv", 0x06: "srlv", 0x07: "srav",
    0x08: "jr", 0x09: "jalr", 0x0C: "syscall", 0x0D: "break",
    0x10: "mfhi", 0x11: "mthi", 0x12: "mflo", 0x13: "mtlo",
    0x18: "mult", 0x19: "multu", 0x1A: "div", 0x1B: "divu",
    0x20: "add", 0x21: "addu", 0x22: "sub", 0x23: "subu",
    0x24: "and", 0x25: "or", 0x26: "xor", 0x27: "nor", 0x2A: "slt", 0x2B: "sltu",
}


def sx16(v: int) -> int:
    v &= 0xFFFF
    return v - 0x10000 if v & 0x8000 else v


@dataclass(frozen=True)
class Insn:
    addr: int
    word: int
    op: str                      # mnemonic
    kind: str                    # alu, load, store, branch, jump, jumpr, call, callr, cop0, cop2, sys, invalid
    rs: int = 0
    rt: int = 0
    rd: int = 0
    imm: int = 0                 # sign- or zero-extended as the instruction uses it
    reads: FrozenSet[int] = field(default_factory=frozenset)
    writes: FrozenSet[int] = field(default_factory=frozenset)
    target: Optional[int] = None  # branch/jump/call target
    size: int = 0                # memory access size
    likely_cond: bool = False    # conditional branch (has a fall-through)

    @property
    def is_cti(self) -> bool:
        """Control transfer with a delay slot."""
        return self.kind in ("branch", "jump", "jumpr", "call", "callr")

    @property
    def is_mem(self) -> bool:
        return self.kind in ("load", "store")


def _fs(*regs: int) -> FrozenSet[int]:
    return frozenset(r for r in regs if r != ZERO)


def decode(w: int, addr: int) -> Insn:
    op = w >> 26
    rs = (w >> 21) & 31
    rt = (w >> 16) & 31
    rd = (w >> 11) & 31
    sa = (w >> 6) & 31
    fn = w & 63
    imm = w & 0xFFFF

    def mk(name, kind, **kw):
        return Insn(addr=addr, word=w, op=name, kind=kind, rs=rs, rt=rt, rd=rd, **kw)

    if op == 0:
        name = _SPECIAL.get(fn)
        if name is None:
            return mk("?", "invalid")
        if name in ("sll", "srl", "sra"):
            if w == 0:
                return mk("nop", "alu")
            return mk(name, "alu", imm=sa, reads=_fs(rt), writes=_fs(rd))
        if name in ("sllv", "srlv", "srav"):
            return mk(name, "alu", reads=_fs(rt, rs), writes=_fs(rd))
        if name == "jr":
            return mk(name, "jumpr", reads=_fs(rs))
        if name == "jalr":
            return mk(name, "callr", reads=_fs(rs), writes=_fs(rd))
        if name in ("syscall", "break"):
            return mk(name, "sys", imm=(w >> 6) & 0xFFFFF)
        if name in ("mfhi", "mflo"):
            return mk(name, "alu", reads=frozenset({HI if name == "mfhi" else LO}), writes=_fs(rd))
        if name in ("mthi", "mtlo"):
            return mk(name, "alu", reads=_fs(rs), writes=frozenset({HI if name == "mthi" else LO}))
        if name in ("mult", "multu", "div", "divu"):
            return mk(name, "alu", reads=_fs(rs, rt), writes=frozenset({HI, LO}))
        return mk(name, "alu", reads=_fs(rs, rt), writes=_fs(rd))

    if op == 1:                                  # REGIMM
        sub = rt
        target = (addr + 4 + (sx16(imm) << 2)) & 0xFFFFFFFF
        names = {0x00: "bltz", 0x01: "bgez", 0x10: "bltzal", 0x11: "bgezal"}
        # The R3000 decodes bit 0 of rt for the condition and rt&0x1E==0x10
        # for link; other rt values alias these. Only the four documented ones
        # appear in compiled code.
        name = names.get(sub)
        if name is None:
            return mk("?", "invalid")
        if name.endswith("al"):
            return mk(name, "call", reads=_fs(rs), writes=frozenset({RA}), target=target, likely_cond=True)
        return mk(name, "branch", reads=_fs(rs), target=target, likely_cond=True, imm=sx16(imm))

    if op in (2, 3):
        target = ((addr + 4) & 0xF0000000) | ((w & 0x03FFFFFF) << 2)
        if op == 2:
            return mk("j", "jump", target=target)
        return mk("jal", "call", target=target, writes=frozenset({RA}))

    if 4 <= op <= 7:
        target = (addr + 4 + (sx16(imm) << 2)) & 0xFFFFFFFF
        name = ("beq", "bne", "blez", "bgtz")[op - 4]
        reads = _fs(rs, rt) if op < 6 else _fs(rs)
        cond = not (op == 4 and rs == rt)        # beq x,x = unconditional
        return mk(name, "branch", reads=reads, target=target, likely_cond=cond, imm=sx16(imm))

    if op in _IMM_ALU:
        name = _IMM_ALU[op]
        v = imm if name in ("andi", "ori", "xori") else sx16(imm)
        return mk(name, "alu", imm=v, reads=_fs(rs), writes=_fs(rt))

    if op == 0x0F:
        return mk("lui", "alu", imm=imm << 16, writes=_fs(rt))

    if op == 0x10:                               # COP0
        if rs == 0x00:
            return mk("mfc0", "cop0", writes=_fs(rt))
        if rs == 0x04:
            return mk("mtc0", "cop0", reads=_fs(rt))
        if rs == 0x10 and fn == 0x10:
            return mk("rfe", "cop0")
        return mk("cop0?", "cop0")

    if op == 0x12:                               # COP2 (GTE)
        if rs & 0x10:
            return mk("cop2", "cop2", imm=w & 0x1FFFFFF)
        names = {0x00: "mfc2", 0x02: "cfc2", 0x04: "mtc2", 0x06: "ctc2"}
        name = names.get(rs)
        if name is None:
            return mk("?", "invalid")
        if name in ("mfc2", "cfc2"):
            return mk(name, "cop2", writes=_fs(rt))
        return mk(name, "cop2", reads=_fs(rt))

    if op in _LOADS:
        name, size, _signed = _LOADS[op]
        reads = _fs(rs, rt) if name in ("lwl", "lwr") else _fs(rs)
        return mk(name, "load", imm=sx16(imm), reads=reads, writes=_fs(rt), size=size)

    if op in _STORES:
        name, size = _STORES[op]
        return mk(name, "store", imm=sx16(imm), reads=_fs(rs, rt), size=size)

    if op == 0x32:
        return mk("lwc2", "load", imm=sx16(imm), reads=_fs(rs), size=4)
    if op == 0x3A:
        return mk("swc2", "store", imm=sx16(imm), reads=_fs(rs), size=4)

    return mk("?", "invalid")


def fmt(i: Insn) -> str:
    """A short disassembly (for logs; never commit listings of game code)."""
    r = REG_NAMES
    if i.op == "nop":
        return "nop"
    if i.kind in ("load", "store"):
        reg = f"$c2_{i.rt}" if i.op in ("lwc2", "swc2") else r[i.rt]
        return f"{i.op} {reg}, {i.imm:#x}({r[i.rs]})"
    if i.target is not None:
        return f"{i.op} {i.target:#010x}"
    if i.op == "lui":
        return f"lui {r[i.rt]}, {i.imm >> 16:#x}"
    if i.op in _IMM_ALU.values():
        return f"{i.op} {r[i.rt]}, {r[i.rs]}, {i.imm:#x}"
    if i.op in ("jr", "jalr"):
        return f"{i.op} {r[i.rs]}"
    return f"{i.op} rs={r[i.rs]} rt={r[i.rt]} rd={r[i.rd]}"
