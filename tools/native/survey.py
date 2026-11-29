"""Survey the game's code for the native port (docs/native-port.md, P0).

Usage:
  python tools/native/survey.py [--json OUT] [--section NAME ...] [--module NAME ...]

Reads the EXE and the overlays from extracted/ (tools/extract.py, the
original disc). For every module (the EXE, each EXEDIR overlay at
0x80132000) it:

- finds the functions by recursive descent from the strong seeds (the EXE
  entry, the overlay's first word, `jal` targets) and resolves GCC jump
  tables (`sltiu`/`lui`/`addu`/`lw`/`jr`); then adds the data words that
  point at code nobody reached yet, if their code decodes cleanly;
- propagates register constants through each function's control flow
  (lui/addiu/ori/addu/or; calls clobber the caller-saved registers), which
  resolves the addresses of loads and stores built from constants;
- reports every access to a hardware register (1F801000-1F802FFF) by
  device and function, data words that hold hardware addresses and the
  functions that read them, scratchpad use, writes to kernel memory
  (below 0x80010000: BIOS table patching), the BIOS call stubs and their
  callers, GTE (COP2) use, ASCII strings each function references, and
  short loops that poll memory without storing (waits on hardware or on
  flags set by callbacks).

The output names functions only by address, plus strings and counts: it
contains no code. `--json` writes the full result (gitignore it, e.g. under
extracted/native/).
"""

from __future__ import annotations

import argparse
import collections
import json
import struct
import sys
from dataclasses import dataclass, field
from pathlib import Path
from typing import Dict, List, Optional, Set, Tuple

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path.insert(0, str(HERE))
from mipsinfo import HI, LO, RA, REG_NAMES, Insn, decode  # noqa: E402

EX = ROOT / "extracted"
EXE_BASE = 0x80041000
OVERLAY_BASE = 0x80132000
OVERLAY_SIZE = 0x30000
NEVER_LOADED = {"EVENT.EXN", "GYOZI.EXN", "O.BIN"}   # game-internals §3

CALLER_SAVED = frozenset([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 24, 25, 31, HI, LO])

# --------------------------------------------------------------------------
# Hardware register names (psx-spx).


def hw_name(phys: int) -> Tuple[str, str]:
    """(device, register) for a physical I/O address."""
    o = phys - 0x1F801000
    if 0 <= o < 0x24:
        return "MEMCTL", f"{phys:#x}"
    if 0x40 <= o < 0x50:
        return "SIO0", {0x40: "JOY_DATA", 0x44: "JOY_STAT", 0x48: "JOY_MODE", 0x4A: "JOY_CTRL",
                        0x4E: "JOY_BAUD"}.get(o, f"{phys:#x}")
    if 0x50 <= o < 0x60:
        return "SIO1", f"{phys:#x}"
    if 0x60 <= o < 0x64:
        return "MEMCTL", "RAM_SIZE"
    if o in (0x70, 0x72):
        return "IRQ", "I_STAT"
    if o in (0x74, 0x76):
        return "IRQ", "I_MASK"
    if 0x80 <= o < 0xF0:
        ch = (o - 0x80) // 0x10
        reg = ("MADR", "BCR", "CHCR", "?")[((o - 0x80) % 0x10) // 4]
        dev = ("MDECin", "MDECout", "GPU", "CDROM", "SPU", "PIO", "OTC")[ch]
        return f"DMA{ch}", f"{dev}.{reg}"
    if 0xF0 <= o < 0x100:
        return "DMACTL", "DPCR" if o < 0xF4 else "DICR"
    if 0x100 <= o < 0x130:
        t = (o - 0x100) // 0x10
        reg = ("COUNT", "MODE", "TARGET", "?")[((o - 0x100) % 0x10) // 4]
        return f"TIMER{t}", reg
    if 0x800 <= o < 0x804:
        return "CDROM", f"CD{o - 0x800}"
    if o in (0x810, 0x814):
        return "GPU", "GP0" if o == 0x810 else "GP1"
    if o in (0x820, 0x824):
        return "MDEC", "MDEC0" if o == 0x820 else "MDEC1"
    if 0xC00 <= o < 0xD80:
        return "SPU", f"VOICE{(o - 0xC00) // 0x10}+{(o - 0xC00) % 0x10:#x}"
    if 0xD80 <= o < 0xE00:
        return "SPU", {0xD80: "MAINVOL_L", 0xD82: "MAINVOL_R", 0xD84: "REVVOL_L", 0xD86: "REVVOL_R",
                       0xD88: "KON", 0xD8A: "KON_HI", 0xD8C: "KOFF", 0xD8E: "KOFF_HI",
                       0xD90: "PMON", 0xD94: "NON", 0xD98: "EON", 0xD9C: "ENDX",
                       0xDA2: "REV_BASE", 0xDA4: "IRQ_ADDR", 0xDA6: "XFER_ADDR", 0xDA8: "XFER_FIFO",
                       0xDAA: "SPUCNT", 0xDAC: "XFER_CTRL", 0xDAE: "SPUSTAT", 0xDB0: "CDVOL_L",
                       0xDB2: "CDVOL_R", 0xDB4: "EXTVOL_L", 0xDB6: "EXTVOL_R"}.get(o, f"CTL{o - 0xD80:#x}")
    if 0xE00 <= o < 0x1000:
        return "SPU", f"INT{o - 0xE00:#x}"
    if 0x1000 <= o < 0x2000:
        return "EXP2", f"{phys:#x}"
    return "IO?", f"{phys:#x}"


def is_io(addr: int) -> bool:
    p = addr & 0x1FFFFFFF
    return 0x1F801000 <= p < 0x1F803000


def is_scratch(addr: int) -> bool:
    return 0x1F800000 <= (addr & 0x1FFFFFFF) < 0x1F800400 and (addr >> 29) in (0, 4)


def is_kernel(addr: int) -> bool:
    return (addr & 0x1FFFFFFF) < 0x10000 and (addr >> 29) in (0, 4, 5)


# --------------------------------------------------------------------------
# BIOS function names (psx-spx, "BIOS Function Summary").

A_NAMES = {
    0x00: "FileOpen", 0x01: "FileSeek", 0x02: "FileRead", 0x03: "FileWrite", 0x04: "FileClose",
    0x05: "FileIoctl", 0x06: "exit", 0x07: "FileGetDeviceFlag", 0x08: "FileGetc", 0x09: "FilePutc",
    0x0A: "todigit", 0x0B: "atof", 0x0C: "strtoul", 0x0D: "strtol", 0x0E: "abs", 0x0F: "labs",
    0x10: "atoi", 0x11: "atol", 0x12: "atob", 0x13: "setjmp", 0x14: "longjmp", 0x15: "strcat",
    0x16: "strncat", 0x17: "strcmp", 0x18: "strncmp", 0x19: "strcpy", 0x1A: "strncpy",
    0x1B: "strlen", 0x1C: "index", 0x1D: "rindex", 0x1E: "strchr", 0x1F: "strrchr",
    0x20: "strpbrk", 0x21: "strspn", 0x22: "strcspn", 0x23: "strtok", 0x24: "strstr",
    0x25: "toupper", 0x26: "tolower", 0x27: "bcopy", 0x28: "bzero", 0x29: "bcmp", 0x2A: "memcpy",
    0x2B: "memset", 0x2C: "memmove", 0x2D: "memcmp", 0x2E: "memchr", 0x2F: "rand", 0x30: "srand",
    0x31: "qsort", 0x32: "strtod", 0x33: "malloc", 0x34: "free", 0x35: "lsearch", 0x36: "bsearch",
    0x37: "calloc", 0x38: "realloc", 0x39: "InitHeap", 0x3A: "SystemErrorExit",
    0x3B: "getchar", 0x3C: "putchar", 0x3D: "gets", 0x3E: "puts", 0x3F: "printf",
    0x40: "SystemErrorUnresolvedException", 0x41: "LoadExeHeader", 0x42: "LoadExeFile",
    0x43: "DoExecute", 0x44: "FlushCache", 0x45: "init_a0_b0_c0_vectors", 0x46: "GPU_dw",
    0x47: "gpu_send_dma", 0x48: "SendGP1Command", 0x49: "GPU_cw", 0x4A: "GPU_cwp",
    0x4B: "send_gpu_linked_list", 0x4C: "gpu_abort_dma", 0x4D: "GetGPUStatus", 0x4E: "gpu_sync",
    0x51: "LoadAndExecute", 0x52: "GetSysSp", 0x54: "CdInit", 0x55: "_bu_init", 0x56: "CdRemove",
    0x5B: "dev_tty_init", 0x5F: "dev_cd_open", 0x60: "dev_cd_read", 0x65: "dev_card_open",
    0x70: "_bu_init", 0x71: "CdInit", 0x72: "CdRemove", 0x78: "CdAsyncSeekL",
    0x7C: "CdAsyncGetStatus", 0x7E: "CdAsyncReadSector", 0x81: "CdAsyncSetMode",
    0x90: "CdromIoIrqFunc1", 0x91: "CdromDmaIrqFunc1", 0x92: "CdromIoIrqFunc2",
    0x93: "CdromDmaIrqFunc2", 0x94: "CdromGetInt5errCode", 0x95: "CdInitSubFunc",
    0x96: "AddCDROMDevice", 0x97: "AddMemCardDevice", 0x98: "AddDuartTtyDevice",
    0x99: "AddDummyTtyDevice", 0x9C: "SetConf", 0x9D: "GetConf", 0x9E: "SetCdromIrqAutoAbort",
    0x9F: "SetMemSize", 0xA0: "WarmBoot", 0xA2: "EnqueueCdIntr", 0xA3: "DequeueCdIntr",
    0xA4: "CdGetLbn", 0xA5: "CdReadSector", 0xA6: "CdGetStatus", 0xA7: "bu_callback_okay",
    0xA8: "bu_callback_err_write", 0xA9: "bu_callback_err_busy", 0xAA: "bu_callback_err_eject",
    0xAB: "_card_info", 0xAC: "_card_async_load_directory", 0xAD: "set_card_auto_format",
    0xAE: "bu_callback_err_prev_write", 0xAF: "card_write_test", 0xB4: "GetSystemInfo",
}
B_NAMES = {
    0x00: "alloc_kernel_memory", 0x01: "free_kernel_memory", 0x02: "init_timer", 0x03: "get_timer",
    0x04: "enable_timer_irq", 0x05: "disable_timer_irq", 0x06: "restart_timer",
    0x07: "DeliverEvent", 0x08: "OpenEvent", 0x09: "CloseEvent", 0x0A: "WaitEvent",
    0x0B: "TestEvent", 0x0C: "EnableEvent", 0x0D: "DisableEvent", 0x0E: "OpenThread",
    0x0F: "CloseThread", 0x10: "ChangeThread", 0x11: "jump_to_00000000h", 0x12: "InitPad",
    0x13: "StartPad", 0x14: "StopPad", 0x15: "OutdatedPadInitAndStart",
    0x16: "OutdatedPadGetButtons", 0x17: "ReturnFromException",
    0x18: "SetDefaultExitFromException", 0x19: "SetCustomExitFromException",
    0x20: "UnDeliverEvent", 0x32: "FileOpen", 0x33: "FileSeek", 0x34: "FileRead",
    0x35: "FileWrite", 0x36: "FileClose", 0x37: "FileIoctl", 0x38: "exit",
    0x39: "FileGetDeviceFlag", 0x3A: "FileGetc", 0x3B: "FilePutc", 0x3C: "getchar",
    0x3D: "putchar", 0x3E: "gets", 0x3F: "puts", 0x40: "chdir", 0x41: "FormatDevice",
    0x42: "firstfile", 0x43: "nextfile", 0x44: "FileRename", 0x45: "FileDelete",
    0x46: "FileUndelete", 0x47: "AddDevice", 0x48: "RemoveDevice",
    0x49: "PrintInstalledDevices", 0x4A: "InitCard", 0x4B: "StartCard", 0x4C: "StopCard",
    0x4D: "_card_info_subfunc", 0x4E: "write_card_sector", 0x4F: "read_card_sector",
    0x50: "allow_new_card", 0x51: "Krom2RawAdd", 0x53: "Krom2Offset", 0x54: "GetLastError",
    0x55: "GetLastFileError", 0x56: "GetC0Table", 0x57: "GetB0Table",
    0x58: "get_bu_callback_port", 0x59: "testdevice", 0x5B: "ChangeClearPad",
    0x5C: "get_card_status", 0x5D: "wait_card_status",
}
C_NAMES = {
    0x00: "EnqueueTimerAndVblankIrqs", 0x01: "EnqueueSyscallHandler", 0x02: "SysEnqIntRP",
    0x03: "SysDeqIntRP", 0x04: "get_free_EvCB_slot", 0x05: "get_free_TCB_slot",
    0x06: "ExceptionHandler", 0x07: "InstallExceptionHandlers", 0x08: "SysInitMemory",
    0x09: "SysInitKernelVariables", 0x0A: "ChangeClearRCnt", 0x0C: "InitDefInt",
    0x0D: "SetIrqAutoAck", 0x12: "InstallDevices", 0x13: "FlushStdInOutPut",
    0x19: "ioabort", 0x1A: "set_card_find_mode", 0x1B: "KernelRedirect",
    0x1C: "AdjustA0Table", 0x1D: "get_card_find_mode",
}
BIOS_NAMES = {0xA0: A_NAMES, 0xB0: B_NAMES, 0xC0: C_NAMES}


def bios_name(table: int, num: int) -> str:
    return BIOS_NAMES[table].get(num, f"?{num:02X}")


# --------------------------------------------------------------------------
# Modules and functions.


@dataclass
class Module:
    name: str
    data: bytes
    base: int

    def __post_init__(self):
        n = len(self.data) // 4
        self.words = struct.unpack("<%dI" % n, self.data[: n * 4])
        self.end = self.base + n * 4
        self._cache: Dict[int, Insn] = {}

    def has(self, addr: int) -> bool:
        return self.base <= addr < self.end and addr % 4 == 0

    def word(self, addr: int) -> int:
        return self.words[(addr - self.base) >> 2]

    def insn(self, addr: int) -> Insn:
        i = self._cache.get(addr)
        if i is None:
            i = decode(self.word(addr), addr)
            self._cache[addr] = i
        return i

    def cstring(self, addr: int, limit: int = 120) -> Optional[str]:
        """A printable ASCII string at addr (4+ chars, NUL-terminated), else None."""
        if not (self.base <= addr < self.end):
            return None
        o = addr - self.base
        out = []
        while o < len(self.data) and len(out) <= limit:
            b = self.data[o]
            if b == 0:
                break
            if not (0x20 <= b < 0x7F or b in (9, 10, 13)):
                return None
            out.append(chr(b))
            o += 1
        if len(out) < 4 or len(out) > limit:
            return None
        return "".join(out)


@dataclass
class Function:
    module: str
    start: int
    seed: str                               # entry, jal, data, overlay_entry
    insns: Set[int] = field(default_factory=set)
    calls: Set[int] = field(default_factory=set)
    tail_calls: Set[int] = field(default_factory=set)
    jumptables: List[Tuple[int, int, int]] = field(default_factory=list)   # (jr addr, table, entries)
    indirect_jumps: List[int] = field(default_factory=list)                  # unresolved jr
    indirect_calls: List[int] = field(default_factory=list)                  # jalr
    bad: Optional[str] = None
    returns: int = 0

    @property
    def end(self) -> int:
        return max(self.insns) + 4 if self.insns else self.start


class Analyzer:
    def __init__(self, mods: List[Module]):
        self.mods = mods
        self.exe = mods[0]
        self.funcs: Dict[Tuple[str, int], Function] = {}

    def module_for(self, mod: Module, addr: int) -> Optional[Module]:
        """Which module a reference from `mod` to addr lands in."""
        if mod.has(addr):
            return mod
        if self.exe.has(addr):
            return self.exe
        return None

    # --- descent ---------------------------------------------------------

    def explore(self, mod: Module, start: int, seed: str) -> Function:
        key = (mod.name, start)
        if key in self.funcs:
            return self.funcs[key]
        f = Function(mod.name, start, seed)
        self.funcs[key] = f
        work = [start]
        limit = 60000
        while work:
            a = work.pop()
            while True:
                if a in f.insns:
                    break
                if not mod.has(a):
                    f.bad = f"runs out of the module at {a:#x}"
                    break
                if len(f.insns) > limit:
                    f.bad = "too large"
                    break
                i = mod.insn(a)
                if i.kind == "invalid":
                    f.bad = f"invalid instruction at {a:#x}"
                    break
                f.insns.add(a)
                if not i.is_cti:
                    a += 4
                    continue
                # delay slot
                ds = a + 4
                if mod.has(ds):
                    di = mod.insn(ds)
                    if di.kind == "invalid":
                        f.bad = f"invalid delay slot at {ds:#x}"
                        break
                    f.insns.add(ds)
                if i.kind == "branch":
                    if i.target is not None:
                        work.append(i.target)
                    if i.likely_cond:
                        a = a + 8
                        continue
                    break
                if i.kind == "call":
                    if i.target is not None:
                        f.calls.add(i.target)
                    if i.likely_cond or i.op == "jal" or True:
                        a = a + 8
                        continue
                if i.kind == "callr":
                    f.indirect_calls.append(a)
                    a = a + 8
                    continue
                if i.kind == "jump":
                    t = i.target
                    if (mod.name, t) in self.funcs or not mod.has(t):
                        f.tail_calls.add(t)
                    else:
                        work.append(t)
                    break
                if i.kind == "jumpr":
                    if i.rs == RA:
                        f.returns += 1
                        break
                    jt = self.jump_table(mod, f, a)
                    if jt is None:
                        f.indirect_jumps.append(a)
                    else:
                        table, entries = jt
                        f.jumptables.append((a, table, len(entries)))
                        work.extend(entries)
                    break
        return f

    def jump_table(self, mod: Module, f: Function, jr_addr: int) -> Optional[Tuple[int, List[int]]]:
        """Resolve `lui at,hi; addu at,at,idx; lw r,lo(at); jr r` (GCC switch)."""
        jr = mod.insn(jr_addr)
        reg = jr.rs
        lw_addr = None
        a = jr_addr - 4
        for _ in range(8):
            if not mod.has(a):
                return None
            i = mod.insn(a)
            if i.op == "lw" and i.rt == reg:
                lw_addr = a
                break
            if reg in i.writes:
                return None
            a -= 4
        if lw_addr is None:
            return None
        lw = mod.insn(lw_addr)
        base_reg, lo = lw.rs, lw.imm
        hi = None
        bound = None
        a = lw_addr - 4
        tracked = {base_reg}
        for _ in range(16):
            if not mod.has(a):
                break
            i = mod.insn(a)
            if i.op == "lui" and i.rt in tracked and hi is None:
                hi = i.imm
            elif i.op == "addu" and i.rd in tracked:
                tracked |= {i.rs, i.rt}
            elif i.op == "sltiu" and bound is None:
                bound = i.imm
            if i.op in ("jr",) or (i.kind == "call"):
                break
            a -= 4
        if hi is None:
            return None
        table = (hi + lo) & 0xFFFFFFFF
        tmod = self.module_for(mod, table)
        if tmod is None:
            return None
        entries = []
        n = bound if bound is not None and 0 < bound <= 1024 else 256
        for k in range(n):
            t = table + 4 * k
            if not tmod.has(t):
                break
            v = tmod.word(t)
            if not mod.has(v):
                if bound is None:
                    break
                return None
            entries.append(v)
        if not entries:
            return None
        return table, entries

    def run(self) -> None:
        exe = self.exe
        pending: List[Tuple[Module, int, str]] = [(exe, 0x800420D0, "entry")]
        for m in self.mods[1:]:
            pending.append((m, m.base, "overlay_entry"))
        self._drain(pending)
        # Data words that point at code nobody reached. Explored in ascending
        # address order, skipping any that an earlier one covered, so a
        # switch's dispatcher claims its case labels before they could be
        # taken for functions.
        for round_ in range(3):
            covered = {m.name: set() for m in self.mods}
            for (mn, _), f in self.funcs.items():
                covered[mn] |= f.insns
            cands = set()
            for m in self.mods:
                for v in m.words:
                    tm = self.module_for(m, v)
                    if tm is None or (tm.name, v) in self.funcs or v in covered[tm.name]:
                        continue
                    cands.add((tm.name, v))
            if not cands:
                break
            byname = {m.name: m for m in self.mods}
            added = 0
            for mn, v in sorted(cands, key=lambda c: (c[0], c[1])):
                tm = byname[mn]
                if v in covered[mn] or (mn, v) in self.funcs or not self._plausible(tm, v):
                    continue
                before = set(self.funcs)
                self._drain([(tm, v, "data")], drop_bad=True)
                for k in set(self.funcs) - before:
                    covered[k[0]] |= self.funcs[k].insns
                added += 1
            if not added:
                break

    def _plausible(self, mod: Module, addr: int) -> bool:
        a = addr
        for _ in range(64):
            if not mod.has(a):
                return False
            i = mod.insn(a)
            if i.kind == "invalid":
                return False
            if i.kind == "jumpr" and i.rs == RA:
                return True
            if i.kind == "jump":
                return True
            a += 4
        return True

    def _drain(self, pending, drop_bad: bool = False) -> None:
        while pending:
            mod, addr, seed = pending.pop()
            if (mod.name, addr) in self.funcs:
                continue
            f = self.explore(mod, addr, seed)
            if drop_bad and f.bad:
                del self.funcs[(mod.name, addr)]
                continue
            for t in f.calls | f.tail_calls:
                tm = self.module_for(mod, t)
                if tm is not None and (tm.name, t) not in self.funcs:
                    pending.append((tm, t, "jal"))


# --------------------------------------------------------------------------
# Constant propagation over a function's instructions.

UNK = None


def propagate(mod: Module, f: Function) -> Dict[int, Dict[int, int]]:
    """Known register values before each instruction of f."""
    order = sorted(f.insns)
    succ: Dict[int, List[int]] = collections.defaultdict(list)
    for a in order:
        i = mod.insn(a)
        prev = mod.insn(a - 4) if (a - 4) in f.insns else None
        if prev is not None and prev.is_cti:
            # a is a delay slot: its successors are the CTI's targets.
            p = prev
            if p.kind == "branch":
                if p.target in f.insns:
                    succ[a].append(p.target)
                if p.likely_cond and (a + 4) in f.insns:
                    succ[a].append(a + 4)
            elif p.kind in ("call", "callr"):
                if (a + 4) in f.insns:
                    succ[a].append(a + 4)
            elif p.kind == "jump":
                if p.target in f.insns:
                    succ[a].append(p.target)
            elif p.kind == "jumpr":
                for jr_at, table, n in f.jumptables:
                    if jr_at == p.addr:
                        tm = mod
                        for k in range(n):
                            t = tm.word(table + 4 * k) if tm.has(table + 4 * k) else None
                            if t in f.insns:
                                succ[a].append(t)
            continue
        if (a + 4) in f.insns:
            succ[a].append(a + 4)

    state: Dict[int, Optional[Dict[int, int]]] = {a: None for a in order}
    state[f.start] = {}
    work = [f.start]
    iters = 0
    while work and iters < 200000:
        iters += 1
        a = work.pop()
        s = state[a]
        if s is None:
            continue
        out = transfer(mod.insn(a), s)
        prev = mod.insn(a - 4) if (a - 4) in f.insns else None
        if prev is not None and prev.kind in ("call", "callr"):
            out = {r: v for r, v in out.items() if r not in CALLER_SAVED}
        for b in succ[a]:
            old = state[b]
            if old is None:
                new = dict(out)
            else:
                new = {r: v for r, v in old.items() if out.get(r) == v}
            if new != old:
                state[b] = new
                work.append(b)
    return {a: s for a, s in state.items() if s is not None}


def transfer(i: Insn, s: Dict[int, int]) -> Dict[int, int]:
    o = dict(s)
    op = i.op

    def kill(*regs):
        for r in regs:
            o.pop(r, None)

    if op == "lui":
        if i.rt:
            o[i.rt] = i.imm
        return o
    if op in ("addiu", "addi") and i.rs in s:
        if i.rt:
            o[i.rt] = (s[i.rs] + i.imm) & 0xFFFFFFFF
        return o
    if op in ("addiu", "addi") and i.rs == 0:
        if i.rt:
            o[i.rt] = i.imm & 0xFFFFFFFF
        return o
    if op == "ori" and (i.rs in s or i.rs == 0):
        if i.rt:
            o[i.rt] = (s.get(i.rs, 0) | i.imm) & 0xFFFFFFFF
        return o
    if op in ("addu", "or") and i.rd:
        a = 0 if i.rs == 0 else s.get(i.rs)
        b = 0 if i.rt == 0 else s.get(i.rt)
        if a is not None and b is not None:
            o[i.rd] = (a + b if op == "addu" else a | b) & 0xFFFFFFFF
            return o
    for r in i.writes:
        o.pop(r, None)
    return o


# --------------------------------------------------------------------------
# The survey.


def load_modules(include_unloaded: bool) -> List[Module]:
    exe = (EX / "SLPM_86.053").read_bytes()
    t_size = struct.unpack_from("<I", exe, 0x1C)[0]
    mods = [Module("SLPM_86.053", exe[0x800: 0x800 + t_size], EXE_BASE)]
    for p in sorted((EX / "CDROM" / "EXEDIR").iterdir()):
        if p.name in NEVER_LOADED and not include_unloaded:
            continue
        mods.append(Module(p.name, p.read_bytes()[:OVERLAY_SIZE], OVERLAY_BASE))
    return mods


def bios_stubs(mod: Module) -> Dict[int, Tuple[int, int]]:
    """addr -> (table, number) for `li t2,T / jr t2 / li t1,N` stubs."""
    out = {}
    w = mod.words
    for k in range(len(w) - 2):
        a, b, c = w[k], w[k + 1], w[k + 2]
        if (a & 0xFFFFFF00) == 0x240A0000 and (a & 0xFF) in (0xA0, 0xB0, 0xC0) and a & 0xFFFF in (0xA0, 0xB0, 0xC0) \
                and b == 0x01400008 and (c & 0xFFFF0000) == 0x24090000:
            out[mod.base + 4 * k] = (a & 0xFF, c & 0xFFFF)
    return out


def survey(mods: List[Module]) -> dict:
    an = Analyzer(mods)
    an.run()
    byname = {m.name: m for m in mods}

    stubs: Dict[Tuple[str, int], Tuple[int, int]] = {}
    for m in mods:
        for a, tn in bios_stubs(m).items():
            stubs[(m.name, a)] = tn

    hw = []          # (device, reg, func_mod, func, addr, rw, size, insn_mod)
    scratch = collections.Counter()
    kernel = []
    strings = collections.defaultdict(set)
    const_loads = collections.defaultdict(set)     # address loaded -> {(mod, func)}
    cop2 = collections.Counter()
    polls = []
    calls_to = collections.defaultdict(set)

    for (mn, start), f in sorted(an.funcs.items()):
        mod = byname[mn]
        for t in f.calls | f.tail_calls:
            tm = an.module_for(mod, t)
            if tm is not None:
                calls_to[(tm.name, t)].add((mn, start))
        try:
            st = propagate(mod, f)
        except RecursionError:
            st = {}
        for a in sorted(f.insns):
            i = mod.insn(a)
            s = st.get(a, {})
            if i.kind == "cop2" or i.op in ("lwc2", "swc2"):
                cop2[(mn, start)] += 1
            if i.is_mem and i.rs in s:
                ea = (s[i.rs] + i.imm) & 0xFFFFFFFF
                rw = "W" if i.kind == "store" else "R"
                if is_io(ea):
                    dev, reg = hw_name(ea & 0x1FFFFFFF)
                    hw.append((dev, reg, mn, start, a, rw, i.size))
                elif is_scratch(ea):
                    scratch[(mn, start)] += 1
                elif is_kernel(ea):
                    kernel.append((mn, start, a, rw, ea))
                elif rw == "R" and i.op == "lw":
                    const_loads[ea].add((mn, start))
            # string references: a register just became a constant address
            if i.op in ("addiu", "ori") and i.rt:
                after = transfer(i, s)
                v = after.get(i.rt)
                if v is not None and v >= 0x80000000:
                    tm = an.module_for(mod, v)
                    if tm is None and byname.get("SLPM_86.053").base <= v < byname["SLPM_86.053"].end + 0x40000:
                        tm = None
                    if tm is not None:
                        sstr = tm.cstring(v)
                        if sstr:
                            strings[(mn, start)].add(sstr)
        # poll loops: a short backward branch over loads with no store
        for a in sorted(f.insns):
            i = mod.insn(a)
            if i.kind != "branch" or i.target is None or i.target > a or a - i.target > 0x40:
                continue
            body = [mod.insn(x) for x in range(i.target, a + 8, 4) if x in f.insns]
            if any(b.kind == "store" for b in body):
                continue
            ncalls = [b for b in body if b.kind in ("call", "callr")]
            loads = [b for b in body if b.kind == "load"]
            if len(ncalls) > 1 or (not loads and not ncalls):
                continue
            s = st.get(i.target, {})
            addrs = []
            for b in loads:
                sb = st.get(b.addr, {})
                if b.rs in sb:
                    ea = (sb[b.rs] + b.imm) & 0xFFFFFFFF
                    addrs.append(f"{hw_name(ea & 0x1FFFFFFF)[0]}.{hw_name(ea & 0x1FFFFFFF)[1]}" if is_io(ea) else f"{ea:#010x}")
                else:
                    addrs.append(f"{b.imm:#x}({REG_NAMES[b.rs]})")
            polls.append({"module": mn, "func": start, "loop": i.target, "branch": a,
                          "loads": addrs, "call": ncalls[0].target if ncalls else None})

    # Data words that hold hardware addresses, and who reads them.
    hw_words = []
    for m in mods:
        for k, v in enumerate(m.words):
            if is_io(v) and (v >> 29) in (0, 4, 5):
                at = m.base + 4 * k
                readers = sorted(const_loads.get(at, ()))
                hw_words.append((m.name, at, v, readers))

    funcs = an.funcs
    return {
        "an": an, "stubs": stubs, "hw": hw, "scratch": scratch, "kernel": kernel,
        "strings": strings, "cop2": cop2, "polls": polls, "hw_words": hw_words,
        "calls_to": calls_to, "funcs": funcs,
    }


def fname(mod: str, addr: int) -> str:
    return f"{addr:08X}" if mod == "SLPM_86.053" else f"{mod.split('.')[0]}:{addr:08X}"


def report(r: dict, sections: List[str], only: Optional[Set[str]]) -> None:
    an, funcs = r["an"], r["funcs"]

    def want(s):
        return not sections or s in sections

    def mod_ok(m):
        return only is None or m in only

    if want("modules"):
        print("== Modules (functions found by recursive descent) ==")
        for m in an.mods:
            if not mod_ok(m.name):
                continue
            fs = [f for (mn, _), f in funcs.items() if mn == m.name]
            ins = set()
            for f in fs:
                ins |= f.insns
            bad = sum(1 for f in fs if f.bad)
            seeds = collections.Counter(f.seed for f in fs)
            jt = sum(len(f.jumptables) for f in fs)
            ij = sum(len(f.indirect_jumps) for f in fs)
            ic = sum(len(f.indirect_calls) for f in fs)
            print(f"{m.name:13} {len(fs):5} functions ({dict(seeds)}), {len(ins) * 4 / 1024:6.1f} KB code "
                  f"of {len(m.data) / 1024:.0f} KB, {jt} jump tables, {ij} unresolved jr, {ic} jalr, {bad} bad")
        print()

    if want("bios"):
        print("== BIOS call stubs (li t2,T; jr t2; li t1,N) and their callers ==")
        for (mn, a), (t, n) in sorted(r["stubs"].items(), key=lambda kv: (kv[1], kv[0])):
            if not mod_ok(mn):
                continue
            callers = r["calls_to"].get((mn, a), set())
            print(f"  {t:02X}({n:02X}) {bios_name(t, n):32} stub {fname(mn, a)}  callers {len(callers)}")
        print()

    if want("hw"):
        print("== Hardware register access by device (constant addresses) ==")
        by_dev = collections.defaultdict(lambda: collections.defaultdict(collections.Counter))
        for dev, reg, mn, start, a, rw, size in r["hw"]:
            if mod_ok(mn):
                by_dev[dev][(mn, start)][f"{reg}:{rw}{size}"] += 1
        for dev in sorted(by_dev):
            print(f"-- {dev}: {len(by_dev[dev])} functions")
            for (mn, start), regs in sorted(by_dev[dev].items()):
                callers = len(r["calls_to"].get((mn, start), ()))
                rs = ", ".join(f"{k}x{v}" if v > 1 else k for k, v in sorted(regs.items()))
                print(f"   {fname(mn, start)} (callers {callers}): {rs}")
        print()
        print("== Data words holding a hardware address, and the functions that load them ==")
        for mn, at, v, readers in r["hw_words"]:
            if not mod_ok(mn):
                continue
            dev, reg = hw_name(v & 0x1FFFFFFF)
            rd = ", ".join(fname(a, b) for a, b in readers) or "-"
            print(f"   {fname(mn, at)} = {v:#010x} {dev}.{reg}   read by {rd}")
        print()

    if want("kernel"):
        print("== Accesses to kernel memory (< 0x10000) ==")
        for mn, start, a, rw, ea in r["kernel"]:
            if mod_ok(mn):
                print(f"   {fname(mn, start)} at {a:#010x}: {rw} {ea:#010x}")
        print()

    if want("scratch"):
        print("== Scratchpad use (functions, accesses) ==")
        for (mn, start), n in sorted(r["scratch"].items()):
            if mod_ok(mn):
                print(f"   {fname(mn, start)}: {n}")
        print()

    if want("cop2"):
        print("== GTE (COP2) use ==")
        per = collections.Counter()
        for (mn, start), n in r["cop2"].items():
            per[mn] += 1
        for mn, n in sorted(per.items()):
            if mod_ok(mn):
                print(f"   {mn}: {n} functions")
        print()

    if want("polls"):
        print("== Short loops that load without storing (polls) ==")
        for p in r["polls"]:
            if not mod_ok(p["module"]):
                continue
            call = f" call {p['call']:#010x}" if p["call"] else ""
            print(f"   {fname(p['module'], p['func'])} loop {p['loop']:#010x}: {', '.join(p['loads'])}{call}")
        print()

    if want("strings"):
        print("== ASCII strings referenced (library identification) ==")
        for (mn, start), ss in sorted(r["strings"].items()):
            if not mod_ok(mn):
                continue
            print(f"   {fname(mn, start)}: " + " | ".join(sorted(s.replace("\n", "\\n") for s in ss)))
        print()


def to_json(r: dict) -> dict:
    out = {"functions": [], "bios_stubs": [], "hw": [], "polls": r["polls"]}
    for (mn, start), f in sorted(r["funcs"].items()):
        out["functions"].append({
            "module": mn, "start": start, "end": f.end, "seed": f.seed, "bad": f.bad,
            "calls": sorted(f.calls), "tail_calls": sorted(f.tail_calls),
            "jumptables": f.jumptables, "indirect_jumps": f.indirect_jumps,
            "indirect_calls": f.indirect_calls, "size": len(f.insns),
            "cop2": r["cop2"].get((mn, start), 0),
            "strings": sorted(r["strings"].get((mn, start), ())),
        })
    for (mn, a), (t, n) in sorted(r["stubs"].items()):
        out["bios_stubs"].append({"module": mn, "addr": a, "table": t, "num": n, "name": bios_name(t, n),
                                  "callers": sorted(r["calls_to"].get((mn, a), ()))})
    for dev, reg, mn, start, a, rw, size in r["hw"]:
        out["hw"].append({"device": dev, "reg": reg, "module": mn, "func": start, "at": a, "rw": rw, "size": size})
    out["hw_words"] = [{"module": mn, "at": at, "value": v, "readers": rd} for mn, at, v, rd in r["hw_words"]]
    out["kernel"] = [{"module": mn, "func": s, "at": a, "rw": rw, "addr": ea} for mn, s, a, rw, ea in r["kernel"]]
    return out


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--json", type=Path)
    ap.add_argument("--section", action="append", default=[],
                    choices=["modules", "bios", "hw", "kernel", "scratch", "cop2", "polls", "strings"])
    ap.add_argument("--module", action="append")
    ap.add_argument("--include-unloaded", action="store_true", help="also EVENT.EXN, GYOZI.EXN, O.BIN")
    a = ap.parse_args()
    mods = load_modules(a.include_unloaded)
    r = survey(mods)
    report(r, a.section, set(a.module) if a.module else None)
    if a.json:
        a.json.parent.mkdir(parents=True, exist_ok=True)
        a.json.write_text(json.dumps(to_json(r), indent=1), encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
