"""List the file reads and VRAM uploads in the EXE and every overlay, with
their arguments resolved where they're constants, by file.

Usage (needs capstone, and the disc extracted to extracted/CDROM with
extracted/files.tsv):
  uv run --with capstone python tools/vram_uploads.py [FOLDER/FILE ...]

With no names it reports every file some code reads. A name may be a folder
("TARA_OBJ") or a file ("FUKUTEST/OPTION.NBN").

For each read of the file (0x80046318: a0 sectors, a1 destination, a2 LBA)
it lists the uploads in the same program whose source falls inside the
file, as a file offset:
  load   0x8004435C(x, y, w, h, [sp+0x10] src)  w in halfwords
  clut   0x80043914(src, row, a2, a3, [sp+0x10] k)  CLUT at src + 512*k:
         rows < 0x20 are 256-colour CLUTs at VRAM (0, 0x1E0 + row)
  slot   0x80048514(slot, src, mode)  a 128x128 sheet: mode 1 8bpp, 2 4bpp
  grid   0x8004A1A0(sheet list, ...)  a grid of 8bpp sheets (game-internals §7)
  six    0x80084E90(six sheets)       the event pictures' 3x2 sheets
Values come from a straight-line pass over each function (branches ignored),
constant global stores (descriptors) and stack stores, so treat the result
as evidence to check, not as proof: an upload whose source is loaded from a
table shows as '?'.
"""

import os
import struct
import sys

import capstone

ROOT = os.path.join(os.path.dirname(__file__), "..", "extracted")
READ = 0x80046318
CALLS = {0x8004435C: "load", 0x80043914: "clut", 0x80048514: "slot", 0x8004A1A0: "grid", 0x80084E90: "six"}
ARGS = ["a0", "a1", "a2", "a3"]
CLOBBERED = ["v0", "v1", "a0", "a1", "a2", "a3"] + [f"t{i}" for i in range(10)] + ["at", "ra"]


def programs():
    yield "SLPM_86.053", 0x80040800, open(os.path.join(ROOT, "SLPM_86.053"), "rb").read()
    d = os.path.join(ROOT, "CDROM", "EXEDIR")
    for name in sorted(os.listdir(d)):
        if name.endswith(".EXN"):
            yield name, 0x80132000, open(os.path.join(d, name), "rb").read()


def u32(x):
    return x & 0xFFFFFFFF


MAX_VALUES = 64


def lift(f, *xs):
    """Apply f to every combination of the possible values (sets), or None."""
    if any(x is None for x in xs):
        return None
    out = {f(*c) & 0xFFFFFFFF for c in __import__("itertools").product(*xs)}
    return frozenset(out) if len(out) <= MAX_VALUES else None


def run(md, data, base, globals_, record, mapped=None):
    """One straight-line pass. Values are sets of possible constants: a
    descriptor slot that several setups fill gives all of them. Fills
    globals_ (address -> set of values) and calls record(target, address,
    args) at each read and upload."""
    regs, stack = {"zero": frozenset({0})}, {}
    pending = None  # a call whose delay slot is being executed
    for insn in md.disasm(data, base):
        op, ops = insn.mnemonic, [o.strip().lstrip("$") for o in insn.op_str.split(",")]
        if op == ".byte":
            regs, stack = {"zero": frozenset({0})}, {}
            continue

        def val(r):
            return regs.get(r)

        def mem(o):  # "-0x3a60($at)" -> (offset, base register)
            off, reg = o.rstrip(")").split("(")
            return int(off, 0) if off else 0, reg.lstrip("$")

        dst = None
        try:
            if op == "lui":
                dst, v = ops[0], frozenset({u32(int(ops[1], 0) << 16)})
            elif op in ("ori", "addiu", "addi", "andi"):
                imm = int(ops[2], 0)
                f = {"ori": lambda x: x | (imm & 0xFFFF), "andi": lambda x: x & imm & 0xFFFF}.get(op, lambda x: x + imm)
                dst, v = ops[0], lift(f, val(ops[1]))
            elif op in ("addu", "add", "or", "subu"):
                f = {"or": lambda x, y: x | y, "subu": lambda x, y: x - y}.get(op, lambda x, y: x + y)
                dst, v = ops[0], lift(f, val(ops[1]), val(ops[2]))
            elif op == "move":
                dst, v = ops[0], val(ops[1])
            elif op == "sll":
                sa = int(ops[2], 0)
                dst, v = ops[0], lift(lambda x: x << sa, val(ops[1]))
            elif op in ("sw", "sh"):
                off, reg = mem(ops[1])
                if reg == "sp":
                    stack[off] = val(ops[0])
                elif val(reg) is not None and len(val(reg)) == 1 and val(ops[0]) is not None and op == "sw":
                    globals_.setdefault(u32(next(iter(val(reg))) + off), set()).update(val(ops[0]))
            elif op in ("lw", "lh", "lhu"):
                off, reg = mem(ops[1])
                dst, v = ops[0], None
                if reg == "sp":
                    v = stack.get(off)
                elif val(reg) is not None:
                    found = set()
                    for b in val(reg):
                        addr = u32(b + off)
                        found |= globals_.get(addr, set())
                        if base <= addr and addr + 4 <= base + len(data) and op == "lw":
                            found.add(struct.unpack_from("<I", data, addr - base)[0])  # the overlay's own data
                        elif mapped and mapped[0] <= addr and addr + 4 <= mapped[0] + len(mapped[1]):
                            m = struct.unpack_from("<I", mapped[1], addr - mapped[0])[0]  # the file read there
                            found.add(m if op == "lw" else m & 0xFFFF)
                    if found and len(found) <= MAX_VALUES:
                        v = frozenset(found) if op == "lw" else frozenset(x & 0xFFFF for x in found)
            else:
                if ops and ops[0] in regs and op not in ("jal", "jr", "j", "b", "beq", "bne", "beqz", "bnez", "blez", "bgtz", "bltz", "bgez", "sb", "nop", "break", "syscall", "mult", "multu", "div", "divu", "mthi", "mtlo"):
                    dst, v = ops[0], None
        except (ValueError, IndexError):
            if ops and ops[0] in regs:
                dst, v = ops[0], None
        if dst and dst != "zero":
            if v is None:
                regs.pop(dst, None)
            else:
                regs[dst] = v

        if pending is not None:  # the call's delay slot has run
            target, at = pending
            pending = None
            if target == READ or target in CALLS:
                record(target, at, [val(r) for r in ARGS] + [stack.get(0x10), stack.get(0x14)])
            for r in CLOBBERED:
                regs.pop(r, None)
        if op == "jal":
            pending = (int(ops[0], 0), insn.address)
        if op == "jr" and ops[0] == "ra":
            regs, stack = {"zero": frozenset({0})}, {}


def main():
    md = capstone.Cs(capstone.CS_ARCH_MIPS, capstone.CS_MODE_MIPS32 + capstone.CS_MODE_LITTLE_ENDIAN)
    md.skipdata = True
    files = {}
    for line in open(os.path.join(ROOT, "files.tsv"), encoding="utf-8"):
        lba, size, path = line.rstrip("\n").split("\t")
        files[int(lba)] = (path.replace("CDROM/", ""), int(size))
    wanted = sys.argv[1:]

    def chosen(path):
        return not wanted or any(path == w or path.startswith(w.rstrip("/") + "/") for w in wanted)

    report = {}
    for name, base, data in programs():
        globals_ = {}
        run(md, data, base, globals_, lambda *a: None)  # collect descriptor stores
        events = []
        run(md, data, base, globals_, lambda t, at, args: events.append((t, at, args)))
        def one(x):
            return next(iter(x)) if x is not None and len(x) == 1 else None

        reads = [(at, args) for t, at, args in events if t == READ and one(args[2]) in files]
        for at, args in reads:
            path, size = files[one(args[2])]
            if not chosen(path) or one(args[1]) is None:
                continue
            dest = one(args[1])
            file_bytes = open(os.path.join(ROOT, "CDROM", path), "rb").read()
            own = []  # this file's bytes at its address: pointer lists in the file resolve
            run(md, data, base, globals_, lambda t, at, a: own.append((t, at, a)), (dest, file_bytes))
            lines = report.setdefault(path, [])
            lines.append(f"  read by {name} at {at:#010x} to {dest:#010x} ({size} bytes)")
            inside = lambda x: x is not None and any(dest <= v < dest + size for v in x)
            fmt = lambda x: "?" if x is None else "/".join(hex(v) for v in sorted(x))
            off = lambda x: "?" if x is None else "/".join(f"+{v - dest:#x}" for v in sorted(x) if dest <= v < dest + size) or "outside"
            for t, uat, uargs in own:
                if t == READ:
                    continue
                kind = CALLS[t]
                if kind == "six":
                    if not any(inside(x) for x in uargs[:6]):
                        continue
                    desc = "six   " + " ".join(off(x) for x in uargs[:6])
                else:
                    src = {"load": uargs[4], "clut": uargs[0], "slot": uargs[1], "grid": uargs[0]}[kind]
                    if not inside(src):
                        continue
                    if kind == "load":
                        desc = f"load  x={fmt(uargs[0])} y={fmt(uargs[1])} w={fmt(uargs[2])} h={fmt(uargs[3])} src {off(uargs[4])}"
                    elif kind == "clut":
                        desc = f"clut  src {off(uargs[0])} row={fmt(uargs[1])} a2={fmt(uargs[2])} a3={fmt(uargs[3])} k={fmt(uargs[4])}"
                    elif kind == "slot":
                        desc = f"slot  {fmt(uargs[0])} src {off(uargs[1])} mode={fmt(uargs[2])}"
                    else:
                        desc = f"grid  list {fmt(uargs[0])} cols={fmt(uargs[3])} rows={fmt(uargs[4])}"
                lines.append(f"    {uat:#010x} {desc}")
    for path in sorted(report):
        print(path)
        print("\n".join(report[path]))


if __name__ == "__main__":
    main()
