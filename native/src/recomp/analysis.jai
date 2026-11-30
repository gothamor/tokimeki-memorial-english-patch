// Function discovery (the same algorithm as tools/native/survey.py,
// game-internals §13): recursive descent from the strong seeds (the EXE
// entry, each overlay's first word, every jal target), GCC jump tables, then
// data words pointing at code nobody reached, in ascending address order so a
// switch's dispatcher claims its case labels first.

EXE_BASE        :: 0x8004_1000;
EXE_ENTRY       :: 0x8004_20D0;
OVERLAY_BASE    :: 0x8013_2000;
OVERLAY_SIZE    :: 0x30000;

Code_Module :: struct {
    name:    string;      // "SLPM_86.053", "GEKO.EXN"
    prefix:  string;      // C name prefix: "f" for the EXE, "GEKO" ...
    index:   s32;         // 0 = the EXE; overlays 1..
    base:    u32;
    words:   [] u32;
    lba:     s64;         // where it starts on the disc
    sectors: s64;
}

module_has :: inline (m: *Code_Module, addr: u32) -> bool {
    return addr >= m.base && addr < m.base + cast(u32) (m.words.count * 4) && (addr & 3) == 0;
}
module_word :: inline (m: *Code_Module, addr: u32) -> u32 { return m.words[(addr - m.base) >> 2]; }
module_insn :: inline (m: *Code_Module, addr: u32) -> Insn { return decode(module_word(m, addr), addr); }

Seed :: enum u8 { ENTRY; OVERLAY_ENTRY; JAL; DATA; }

Jump_Table :: struct {
    jr_addr: u32;
    table:   u32;
    entries: [] u32;
}

Function :: struct {
    module:      *Code_Module;
    start:       u32;
    seed:        Seed;
    insns:       [] u32;          // sorted
    calls:       [..] u32;        // jal and tail-jump targets
    jump_tables: [..] Jump_Table;
    bad:         string;
}

Program :: struct {
    entry:     u32 = EXE_ENTRY;               // the function tk_run calls; also the first seed
    modules:   [..] *Code_Module;
    functions: [..] *Function;                 // every module, in discovery order
    by_module: [..] Table(u32, *Function);     // per module index: start -> function
    hooks:     [..] Hook;                      // native/data/hooks.txt, in file order (the hook index)
    debug:     bool;                           // emit debugger checks (tkn --gdb builds)
}

Hook :: struct {
    module: *Code_Module;
    addr:   u32;
    name:   string;
}

find_hook :: (p: *Program, f: *Function) -> s64 {
    for p.hooks  if it.module == f.module && it.addr == f.start  return it_index;
    return -1;
}

module_for :: (p: *Program, from: *Code_Module, addr: u32) -> *Code_Module {
    if module_has(from, addr)  return from;
    if module_has(p.modules[0], addr)  return p.modules[0];
    return null;
}

find_function :: (p: *Program, m: *Code_Module, addr: u32) -> *Function {
    found, f := table_find(*p.by_module[m.index], addr);
    return ifx found then f else null;
}

#scope_file

Bitset :: struct { bits: [] u64; }
bit_test :: inline (b: *Bitset, i: s64) -> bool { return (b.bits[i >> 6] >> (i & 63)) & 1 != 0; }
bit_set  :: inline (b: *Bitset, i: s64) { b.bits[i >> 6] |= (cast(u64) 1) << (i & 63); }
bit_clear :: inline (b: *Bitset, i: s64) { b.bits[i >> 6] &= ~((cast(u64) 1) << (i & 63)); }

explore :: (p: *Program, m: *Code_Module, start: u32, seed: Seed, scratch: *Bitset) -> *Function {
    f := New(Function);
    f.module = m;
    f.start = start;
    f.seed = seed;
    visited: [..] u32;
    visited.allocator = temp;
    work: [..] u32;
    work.allocator = temp;
    array_add(*work, start);
    LIMIT :: 60000;

    mark :: (a: u32) #expand {
        bit_set(scratch, cast(s64) ((a - m.base) >> 2));
        array_add(*visited, a);
    }
    seen :: (a: u32) -> bool #expand { return bit_test(scratch, cast(s64) ((a - m.base) >> 2)); }

    while work.count && !f.bad {
        a := pop(*work);
        while true {
            if !module_has(m, a) { f.bad = sprint("runs out of the module at %", hex32(a)); break; }
            if seen(a) {
                // A branch into another branch's delay slot (libgte's
                // hand-written square root at 0x800A1168 does it): entered
                // that way, the slot runs as an ordinary instruction and
                // execution goes on after it, which nothing else may reach.
                if module_has(m, a - 4) && seen(a - 4) && is_cti(module_insn(m, a - 4)) && !is_cti(module_insn(m, a))
                    && module_has(m, a + 4) && !seen(a + 4) {
                    a += 4;
                    continue;
                }
                break;
            }
            if visited.count > LIMIT { f.bad = "too large"; break; }
            i := decode(module_word(m, a), a);
            if i.kind == .INVALID { f.bad = sprint("invalid instruction at %", hex32(a)); break; }
            mark(a);
            if !is_cti(i) { a += 4; continue; }
            ds := a + 4;
            if module_has(m, ds) && !seen(ds) {
                di := decode(module_word(m, ds), ds);
                if di.kind == .INVALID { f.bad = sprint("invalid delay slot at %", hex32(ds)); break; }
                mark(ds);
            }
            if i.kind == {
              case .BRANCH;
                array_add(*work, i.target);
                if i.conditional { a += 8; continue; }
                break;
              case .CALL;
                array_add(*f.calls, i.target);
                a += 8; continue;
              case .CALLR;
                a += 8; continue;
              case .JUMP;
                t := i.target;
                if find_function(p, m, t) || !module_has(m, t)  array_add(*f.calls, t);
                else array_add(*work, t);
                break;
              case .JUMPR;
                if i.rs == REG_RA  break;
                jt, ok := resolve_jump_table(p, m, a);
                if ok {
                    array_add(*f.jump_tables, jt);
                    for jt.entries  array_add(*work, it);
                }
                break;
            }
            break;
        }
    }
    for visited  bit_clear(scratch, cast(s64) ((it - m.base) >> 2));
    quick_sort(visited, (a: u32, b: u32) -> s64 { return cast(s64) a - cast(s64) b; });
    f.insns = array_copy(visited);
    return f;
}

// `lui at,hi; addu at,at,idx; lw r,lo(at); jr r`, bounded by an earlier sltiu.
resolve_jump_table :: (p: *Program, m: *Code_Module, jr_addr: u32) -> Jump_Table, bool {
    jt: Jump_Table;
    jt.jr_addr = jr_addr;
    reg := decode(module_word(m, jr_addr), jr_addr).rs;
    lw_addr: u32;
    a := jr_addr - 4;
    for 1..8 {
        if !module_has(m, a)  return jt, false;
        i := module_insn(m, a);
        if i.op == .LW && i.rt == reg { lw_addr = a; break; }
        if i.writes & reg_bit(reg)  return jt, false;
        a -= 4;
    }
    if !lw_addr  return jt, false;
    lw := module_insn(m, lw_addr);
    // Follow the base register back: lui + addiu/ori give the table, addu
    // joins the index (its chain ends at the sll that scales it). The base
    // may be set up before a loop, as libgs's 0x8009B4D4 (s6 = 0x800B2D10,
    // 20 instructions back), so look up to 40 instructions.
    tracked: u64 = reg_bit(lw.rs);
    constant: s64 = lw.imm;
    hi_found := false;
    bound: s64 = -1;
    a = lw_addr - 4;
    for 1..40 {
        if !module_has(m, a) || (!tracked && bound >= 0)  break;
        i := module_insn(m, a);
        if i.op == .SLTIU && bound < 0  bound = i.imm;
        hit := i.writes & tracked;
        if hit {
            tracked &= ~hit;
            if i.op == {
              case .LUI;   constant += cast(s64) cast,no_check(u32) i.imm; hi_found = true;
              case .ADDIU; constant += i.imm; tracked |= reg_bit(i.rs);
              case .ORI;   constant += i.imm; tracked |= reg_bit(i.rs);
              case .ADDU;  tracked |= reg_bit(i.rs) | reg_bit(i.rt);
              case .SLL;   // the index, scaled: not part of the base
              case;        // something else: the index side
            }
        }
        if i.op == .JR || i.kind == .CALL  break;
        a -= 4;
    }
    if !hi_found  return jt, false;
    table := cast(u32) (constant & 0xFFFF_FFFF);
    tm := module_for(p, m, table);
    if !tm  return jt, false;
    entries: [..] u32;
    n := ifx bound > 0 && bound <= 1024 then bound else 256;
    for k: 0..n - 1 {
        at := table + cast(u32) (4 * k);
        if !module_has(tm, at)  break;
        v := module_word(tm, at);
        if !module_has(m, v) {
            if bound < 0  break;
            array_free(entries);
            return jt, false;
        }
        array_add(*entries, v);
    }
    if !entries.count  return jt, false;
    jt.table = table;
    jt.entries = entries;
    return jt, true;
}

plausible :: (m: *Code_Module, addr: u32) -> bool {
    a := addr;
    for 1..64 {
        if !module_has(m, a)  return false;
        i := module_insn(m, a);
        if i.kind == .INVALID  return false;
        if i.kind == .JUMPR || i.kind == .JUMP  return true;
        a += 4;
    }
    return true;
}

Pending :: struct { m: *Code_Module; addr: u32; seed: Seed; }

drain :: (p: *Program, pending: *[..] Pending, scratch: [] Bitset, drop_bad: bool) {
    while pending.count {
        q := pop(pending);
        if find_function(p, q.m, q.addr)  continue;
        f := explore(p, q.m, q.addr, q.seed, *scratch[q.m.index]);
        if drop_bad && f.bad  continue;
        table_set(*p.by_module[q.m.index], q.addr, f);
        array_add(*p.functions, f);
        for f.calls {
            tm := module_for(p, q.m, it);
            if tm && !find_function(p, tm, it)  array_add(pending, .{tm, it, .JAL});
        }
    }
}

#scope_export

hex32 :: (v: u32) -> string { return tprint("0x%", formatInt(v, base = 16, minimum_digits = 8)); }

discover :: (p: *Program) {
    for p.modules  array_add(*p.by_module, Table(u32, *Function).{});
    scratch := NewArray(p.modules.count, Bitset);
    for p.modules  scratch[it_index].bits = NewArray((it.words.count + 63) / 64, u64);
    defer { for scratch  array_free(it.bits); array_free(scratch); }

    pending: [..] Pending;
    array_add(*pending, .{p.modules[0], p.entry, .ENTRY});
    for 1..p.modules.count - 1  array_add(*pending, .{p.modules[it], p.modules[it].base, .OVERLAY_ENTRY});
    drain(p, *pending, scratch, drop_bad = false);

    for round: 1..3 {
        covered := NewArray(p.modules.count, Bitset);
        for p.modules  covered[it_index].bits = NewArray((it.words.count + 63) / 64, u64);
        defer { for covered  array_free(it.bits); array_free(covered); }
        // "Covered" means a jump table's case label: those belong to their
        // switch. Any other referenced address becomes an entry, even inside
        // code another function reaches: the EXE calls NAME_ENT.EXN's
        // 0x80144AD0 through a pointer, and that code is also reached from
        // 0x80144908.
        cover :: (covered: [] Bitset, f: *Function) {
            for jt: f.jump_tables  for jt.entries  bit_set(*covered[f.module.index], cast(s64) ((it - f.module.base) >> 2));
        }
        for p.functions  cover(covered, it);

        Cand :: struct { m: *Code_Module; addr: u32; }
        cands: [..] Cand;
        cands.allocator = temp;
        consider :: (p: *Program, covered: [] Bitset, cands: *[..] Cand, m: *Code_Module, v: u32) {
            tm := module_for(p, m, v);
            if !tm && m.index == 0 && v >= OVERLAY_BASE && v < OVERLAY_BASE + OVERLAY_SIZE && (v & 3) == 0 {
                // The EXE refers into the overlay window (its per-mode entry
                // switch 0x800790EC-0x80079498 stores 0x80144AD0 etc. at
                // 0x80123110) without saying which overlay: a candidate in
                // each, kept where it is plausible code.
                for o: p.modules {
                    if o.index == 0 || find_function(p, o, v)  continue;
                    if bit_test(*covered[o.index], cast(s64) ((v - o.base) >> 2))  continue;
                    array_add(cands, .{o, v});
                }
                return;
            }
            if !tm || find_function(p, tm, v)  return;
            if bit_test(*covered[tm.index], cast(s64) ((v - tm.base) >> 2))  return;
            array_add(cands, .{tm, v});
        }
        for m: p.modules {
            // Data words (pointer tables, step machines) ...
            for v: m.words  consider(p, covered, *cands, m, v);
            // ... and addresses the code builds with lui + addiu/ori and
            // passes in a register, such as an event handler (the game's
            // root-counter handler 0x800423D4, set up at 0x80042498).
            pair_from :: (p: *Program, covered: [] Bitset, cands: *[..] Cand, m: *Code_Module, start: s64, rt: u32, hi: u32) {
                for n: 0..7 {
                    if start + n >= m.words.count  break;
                    i := decode(m.words[start + n], m.base + cast(u32) ((start + n) * 4));
                    if (i.op == .ADDIU || i.op == .ORI) && i.rs == rt {
                        v := ifx i.op == .ADDIU then hi + cast,no_check(u32) i.imm else hi | cast(u32) i.imm;
                        consider(p, covered, cands, m, v);
                        return;
                    }
                    if i.writes & reg_bit(cast(u8) rt)  return;
                }
            }
            for w, k: m.words {
                if (w >> 26) != 0x0F  continue;   // lui
                rt := (w >> 16) & 31;
                hi := (w & 0xFFFF) << 16;
                pair_from(p, covered, *cands, m, k + 1, rt, hi);
                // A lui in a branch's delay slot pairs with an addiu at the
                // branch target too: the EXE's per-mode switch does
                // `beq v1, 0xC2, case; lui t0, 0x8014` and the case starts
                // with `addiu t0, t0, 0x2974` (ETC.EXN's entry, state 0xC2).
                if k > 0 {
                    b := decode(m.words[k - 1], m.base + cast(u32) ((k - 1) * 4));
                    if (b.kind == .BRANCH || b.kind == .JUMP) && b.has_target && module_has(m, b.target)
                        pair_from(p, covered, *cands, m, cast(s64) ((b.target - m.base) >> 2), rt, hi);
                }
            }
        }
        if !cands.count  break;
        quick_sort(cands, (a: Cand, b: Cand) -> s64 {
            if a.m.index != b.m.index  return a.m.index - b.m.index;
            return cast(s64) a.addr - cast(s64) b.addr;
        });
        added := 0;
        previous: Cand;
        for c: cands {
            if c.m == previous.m && c.addr == previous.addr  continue;
            previous = c;
            if bit_test(*covered[c.m.index], cast(s64) ((c.addr - c.m.base) >> 2))  continue;
            if find_function(p, c.m, c.addr) || !plausible(c.m, c.addr)  continue;
            before := p.functions.count;
            array_add(*pending, .{c.m, c.addr, .DATA});
            drain(p, *pending, scratch, drop_bad = true);
            for before..p.functions.count - 1  cover(covered, p.functions[it]);
            added += 1;
        }
        if !added  break;
    }
}

// The BIOS call pattern: li t2,0xA0|0xB0|0xC0 just before `jr t2` (the
// stubs) or `jalr t2` (inline, as libgte's _patch_gte 0x800AA110 does).
bios_vector_at :: (m: *Code_Module, jr_addr: u32) -> u32 {
    jr := module_insn(m, jr_addr);
    if (jr.op != .JR && jr.op != .JALR) || jr.rs != 10  return 0;
    a := jr_addr - 4;
    for 1..2 {
        if !module_has(m, a)  return 0;
        i := module_insn(m, a);
        if i.op == .ADDIU && i.rt == 10 && i.rs == 0 && (i.imm == 0xA0 || i.imm == 0xB0 || i.imm == 0xC0)
            return cast(u32) i.imm;
        if i.writes & reg_bit(10)  return 0;
        a -= 4;
    }
    return 0;
}
