// C generation (docs/native-port.md "Recompiler"). Every guest function
// becomes `void NAME(Tk *t)`; branches become gotos to labels; jal is a C
// call and `jr ra` a return; jump tables become switches. The output is
// game code: it is written only to the build folder, never committed.

RECOMP_VERSION :: 4;   // bump when the generated code changes meaning

Emit_Stats :: struct {
    functions:            s64;
    instructions:         s64;
    load_delay_fixed:     s64;   // the next instruction reads a load's old value: emitted exactly
    load_delay_cti:       s64;   // ... and is a branch: emitted without the delay (reported)
    cti_in_delay_slot:    s64;
    indirect_jumps:       s64;   // jr that isn't ra, a table or a BIOS stub
    bios_stubs:           s64;
    hooked:               s64;
}

func_name :: (f: *Function) -> string { return tprint("%_%", f.module.prefix, formatInt(f.start, base = 16, minimum_digits = 8)); }

#scope_file

Emitter :: struct {
    p:      *Program;
    f:      *Function;
    b:      *String_Builder;
    stats:  *Emit_Stats;
    labels: Table(u32, bool);
    in_f:   Table(u32, bool);
}

R :: (r: u8) -> string { return ifx r == 0 then "0u" else tprint("t->r[%]", r); }

imm_u32 :: (v: s32) -> string { return tprint("0x%u", formatInt(cast,no_check(u32) v, base = 16)); }

addr_expr :: (i: Insn) -> string {
    if i.rs == 0  return imm_u32(i.imm);
    if i.imm == 0  return R(i.rs);
    return tprint("% + %", R(i.rs), imm_u32(i.imm));
}

hexs :: (v: u32) -> string { return tprint("0x%u", formatInt(v, base = 16, minimum_digits = 8)); }

// The value a load produces, as an expression.
load_expr :: (i: Insn) -> string {
    pc := hexs(i.addr);
    a := addr_expr(i);
    if i.op == {
      case .LB;  return tprint("tk_lb(t, %, %)", a, pc);
      case .LBU; return tprint("tk_lbu(t, %, %)", a, pc);
      case .LH;  return tprint("tk_lh(t, %, %)", a, pc);
      case .LHU; return tprint("tk_lhu(t, %, %)", a, pc);
      case .LW;  return tprint("tk_lw(t, %, %)", a, pc);
      case .LWL; return tprint("tk_lwl(t, %, %, %)", a, R(i.rt), pc);
      case .LWR; return tprint("tk_lwr(t, %, %, %)", a, R(i.rt), pc);
    }
    return "0u";
}

// One non-control-transfer instruction as C statements.
simple :: (e: *Emitter, i: Insn) -> string {
    pc := hexs(i.addr);
    d := i.rd;
    set :: (reg: u8, value: string) -> string {
        if reg == 0  return "";
        return tprint("t->r[%] = %;", reg, value);
    }
    if i.op == {
      case .NOP;  return "";
      case .SLL;  return set(d, tprint("% << %", R(i.rt), i.sa));
      case .SRL;  return set(d, tprint("% >> %", R(i.rt), i.sa));
      case .SRA;  return set(d, tprint("(u32)((s32)% >> %)", R(i.rt), i.sa));
      case .SLLV; return set(d, tprint("% << (% & 31)", R(i.rt), R(i.rs)));
      case .SRLV; return set(d, tprint("% >> (% & 31)", R(i.rt), R(i.rs)));
      case .SRAV; return set(d, tprint("(u32)((s32)% >> (% & 31))", R(i.rt), R(i.rs)));
      case .MFHI; return set(d, "t->hi");
      case .MFLO; return set(d, "t->lo");
      case .MTHI; return tprint("t->hi = %;", R(i.rs));
      case .MTLO; return tprint("t->lo = %;", R(i.rs));
      case .MULT;  return tprint("tk_mult(t, %, %);", R(i.rs), R(i.rt));
      case .MULTU; return tprint("tk_multu(t, %, %);", R(i.rs), R(i.rt));
      case .DIV;   return tprint("tk_div(t, %, %);", R(i.rs), R(i.rt));
      case .DIVU;  return tprint("tk_divu(t, %, %);", R(i.rs), R(i.rt));
      // add/addi/sub trap on signed overflow on the R3000; compiled code
      // doesn't rely on it, so they wrap like addu.
      case .ADD;  #through;
      case .ADDU; return set(d, tprint("% + %", R(i.rs), R(i.rt)));
      case .SUB;  #through;
      case .SUBU; return set(d, tprint("% - %", R(i.rs), R(i.rt)));
      case .AND;  return set(d, tprint("% & %", R(i.rs), R(i.rt)));
      case .OR;   return set(d, tprint("% | %", R(i.rs), R(i.rt)));
      case .XOR;  return set(d, tprint("% ^ %", R(i.rs), R(i.rt)));
      case .NOR;  return set(d, tprint("~(% | %)", R(i.rs), R(i.rt)));
      case .SLT;  return set(d, tprint("(u32)((s32)% < (s32)%)", R(i.rs), R(i.rt)));
      case .SLTU; return set(d, tprint("(u32)(% < %)", R(i.rs), R(i.rt)));
      case .ADDI; #through;
      case .ADDIU; return set(i.rt, ifx i.rs == 0 then imm_u32(i.imm) else tprint("% + %", R(i.rs), imm_u32(i.imm)));
      case .SLTI;  return set(i.rt, tprint("(u32)((s32)% < %)", R(i.rs), i.imm));
      case .SLTIU; return set(i.rt, tprint("(u32)(% < %)", R(i.rs), imm_u32(i.imm)));
      case .ANDI;  return set(i.rt, tprint("% & %", R(i.rs), imm_u32(i.imm)));
      case .ORI;   return set(i.rt, ifx i.rs == 0 then imm_u32(i.imm) else tprint("% | %", R(i.rs), imm_u32(i.imm)));
      case .XORI;  return set(i.rt, tprint("% ^ %", R(i.rs), imm_u32(i.imm)));
      case .LUI;   return set(i.rt, imm_u32(i.imm));

      case .LB; #through;
      case .LBU; #through;
      case .LH; #through;
      case .LHU; #through;
      case .LW; #through;
      case .LWL; #through;
      case .LWR;
        if i.rt == 0  return tprint("(void)%;", load_expr(i));
        return tprint("t->r[%] = %;", i.rt, load_expr(i));
      case .SB;  return tprint("tk_sb(t, %, %, %);", addr_expr(i), R(i.rt), pc);
      case .SH;  return tprint("tk_sh(t, %, %, %);", addr_expr(i), R(i.rt), pc);
      case .SW;  return tprint("tk_sw(t, %, %, %);", addr_expr(i), R(i.rt), pc);
      case .SWL; return tprint("tk_swl(t, %, %, %);", addr_expr(i), R(i.rt), pc);
      case .SWR; return tprint("tk_swr(t, %, %, %);", addr_expr(i), R(i.rt), pc);

      case .LWC2; return tprint("t->api->gte_write(t, %, tk_lw(t, %, %), %);", i.rt, addr_expr(i), pc, pc);
      case .SWC2; return tprint("tk_sw(t, %, t->api->gte_read(t, %, %), %);", addr_expr(i), i.rt, pc, pc);
      case .MFC2; return set(i.rt, tprint("t->api->gte_read(t, %, %)", i.rd, pc));
      case .CFC2; return set(i.rt, tprint("t->api->gte_read(t, %, %)", i.rd + 32, pc));
      case .MTC2; return tprint("t->api->gte_write(t, %, %, %);", i.rd, R(i.rt), pc);
      case .CTC2; return tprint("t->api->gte_write(t, %, %, %);", i.rd + 32, R(i.rt), pc);
      case .COP2; return tprint("t->api->gte_cmd(t, %, %);", hexs(cast(u32) i.imm), pc);

      case .MFC0; return set(i.rt, tprint("t->api->mfc0(t, %, %)", i.rd, pc));
      case .MTC0; return tprint("t->api->mtc0(t, %, %, %);", i.rd, R(i.rt), pc);
      case .RFE;  return tprint("t->api->rfe(t, %);", pc);
      case .SYSCALL; return tprint("t->api->syscall(t, %, %);", i.imm, pc);
      case .BREAK;   return tprint("t->api->brk(t, %, %);", i.imm, pc);
    }
    return tprint("t->api->unsupported(t, TK_UNSUPPORTED_INSTRUCTION, %);", pc);
}

cond_expr :: (i: Insn) -> string {
    if i.op == {
      case .BEQ;  return tprint("% == %", R(i.rs), R(i.rt));
      case .BNE;  return tprint("% != %", R(i.rs), R(i.rt));
      case .BLEZ; return tprint("(s32)% <= 0", R(i.rs));
      case .BGTZ; return tprint("(s32)% > 0", R(i.rs));
      case .BLTZ; #through;
      case .BLTZAL; return tprint("(s32)% < 0", R(i.rs));
      case .BGEZ; #through;
      case .BGEZAL; return tprint("(s32)% >= 0", R(i.rs));
    }
    return "1";
}

// The statement that calls the guest function at `target`.
call_stmt :: (e: *Emitter, target: u32, pc: u32) -> string {
    tm := module_for(e.p, e.f.module, target);
    if tm {
        g := find_function(e.p, tm, target);
        if g  return tprint("%(t);", func_name(g));
    }
    return tprint("tk_icall(t, %, %);", hexs(target), hexs(pc));
}

delay_slot :: (e: *Emitter, cti: Insn) -> string {
    ds_addr := cti.addr + 4;
    if !module_has(e.f.module, ds_addr)  return "";
    ds := module_insn(e.f.module, ds_addr);
    if is_cti(ds) {
        e.stats.cti_in_delay_slot += 1;
        return tprint("t->api->unsupported(t, TK_UNSUPPORTED_CTI_IN_DELAY_SLOT, %);", hexs(ds_addr));
    }
    return simple(e, ds);
}

label :: (e: *Emitter, a: u32) -> string { return tprint("L_%", formatInt(a, base = 16, minimum_digits = 8)); }

// A control transfer with its delay slot. Returns the C and whether
// execution can continue at cti.addr + 8.
cti_stmt :: (e: *Emitter, i: Insn) -> string, falls: bool {
    pc := i.addr;
    ds := delay_slot(e, i);
    if i.kind == {
      case .BRANCH;
        if !i.conditional  return tprint("% goto %;", ds, label(e, i.target)), false;
        return tprint("{ int c = %; % if (c) goto %; }", cond_expr(i), ds, label(e, i.target)), true;

      case .CALL;
        link := tprint("t->r[31] = %;", hexs(pc + 8));
        if i.op == .JAL  return tprint("% % %", link, ds, call_stmt(e, i.target, pc)), true;
        return tprint("{ int c = %; % % if (c) %}", cond_expr(i), link, ds, call_stmt(e, i.target, pc)), true;

      case .JUMP;
        tm := module_for(e.p, e.f.module, i.target);
        g: *Function;
        if tm  g = find_function(e.p, tm, i.target);
        if g && i.target != e.f.start  return tprint("% __attribute__((musttail)) return %(t);", ds, func_name(g)), false;
        if table_contains(*e.in_f, i.target)  return tprint("% goto %;", ds, label(e, i.target)), false;
        return tprint("% tk_icall(t, %, %); return;", ds, hexs(i.target), hexs(pc)), false;

      case .JUMPR;
        if i.rs == REG_RA  return tprint("% return;", ds), false;
        vector := bios_vector_at(e.f.module, pc);
        if vector {
            e.stats.bios_stubs += 1;
            return tprint("% t->api->bios(t, %, %); return;", ds, hexs(vector), hexs(pc)), false;
        }
        for jt: e.f.jump_tables {
            if jt.jr_addr != pc  continue;
            b: String_Builder;
            print_to_builder(*b, "{ u32 tg = %; % switch (tg) {", R(i.rs), ds);
            done: Table(u32, bool);
            done.allocator = temp;
            for jt.entries {
                if table_contains(*done, it)  continue;
                table_set(*done, it, true);
                print_to_builder(*b, " case %: goto %;", hexs(it), label(e, it));
            }
            print_to_builder(*b, " default: t->api->bad_jump(t, tg, %); return; } }", hexs(pc));
            return builder_to_string(*b), false;
        }
        e.stats.indirect_jumps += 1;
        // A jump to the address the function was called from is a return
        // (hand-written code keeps ra in another register: the patch's
        // `expand` does `move a0, ra` ... `jr a0`). Entered by a save
        // state's resume (entry_ra 1, unknown), it's taken as one: the
        // resume goes on at r31.
        return tprint("{ u32 tg = %; % if (tg == entry_ra) return; if (entry_ra == 1u) { t->r[31] = tg; return; } tk_icall(t, tg, %); return; }", R(i.rs), ds, hexs(pc)), false;

      case .CALLR;
        link := ifx i.rd then tprint("t->r[%] = %;", i.rd, hexs(pc + 8)) else "";
        vector := bios_vector_at(e.f.module, pc);
        if vector {
            e.stats.bios_stubs += 1;
            return tprint("% % t->api->bios(t, %, %);", link, ds, hexs(vector), hexs(pc)), true;
        }
        return tprint("{ u32 tg = %; % % tk_icall(t, tg, %); }", R(i.rs), link, ds, hexs(pc)), true;
    }
    return "", false;
}

Unit :: struct {
    addr:    u32;
    is_cti:  bool;     // a CTI with its delay slot
    falls:   u32;      // where execution continues, 0 if it doesn't
}

#scope_export

// Where a save state can re-enter a function (runtime/states.jai): the
// instruction after each call and its delay slot, when the function goes
// on there. Loading a state calls the function holding the saved return
// address with t->enter_pc set, and it jumps there (tk_continue,
// recompile.jai); when it returns, the next frame up is entered the same
// way at r31.
return_sites :: (p: *Program, f: *Function) -> [..] u32 {
    sites: [..] u32;
    sites.allocator = temp;
    if find_hook(p, f) >= 0  return sites;
    m := f.module;
    in_f: Table(u32, bool);
    in_f.allocator = temp;
    for f.insns  table_set(*in_f, it, true);
    is_ds: Table(u32, bool);
    is_ds.allocator = temp;
    for a: f.insns  if is_cti(module_insn(m, a))  table_set(*is_ds, a + 4, true);
    for a: f.insns {
        if table_contains(*is_ds, a)  continue;   // a call in a delay slot isn't run
        i := module_insn(m, a);
        if (i.kind == .CALL || i.kind == .CALLR) && table_contains(*in_f, a + 8)  array_add(*sites, a + 8);
    }
    return sites;
}

emit_function :: (p: *Program, f: *Function, b: *String_Builder, stats: *Emit_Stats) {
    hook := find_hook(p, f);
    if hook >= 0 {
        // Replaced by native code (native/data/hooks.txt).
        if p.debug  print_to_builder(b, "void %(Tk *t) { if (t->dbg) t->api->debug(t, %); t->api->hook(t, %); } /* % */\n\n", func_name(f), hexs(f.start), hook, p.hooks[hook].name);
        else print_to_builder(b, "void %(Tk *t) { t->api->hook(t, %); } /* % */\n\n", func_name(f), hook, p.hooks[hook].name);
        stats.functions += 1;
        stats.hooked += 1;
        return;
    }
    e: Emitter;
    e.p = p; e.f = f; e.b = b; e.stats = stats;
    e.labels.allocator = temp;
    e.in_f.allocator = temp;
    m := f.module;
    for f.insns  table_set(*e.in_f, it, true);

    // Delay slots consumed by their CTI.
    is_ds: Table(u32, bool);
    is_ds.allocator = temp;
    for a: f.insns {
        i := module_insn(m, a);
        if is_cti(i)  table_set(*is_ds, a + 4, true);
    }
    // Labels: entry, branch and jump targets, jump-table entries.
    table_set(*e.labels, f.start, true);
    for a: f.insns {
        i := module_insn(m, a);
        if (i.kind == .BRANCH || i.kind == .JUMP) && table_contains(*e.in_f, i.target)  table_set(*e.labels, i.target, true);
    }
    for jt: f.jump_tables  for jt.entries  table_set(*e.labels, it, true);
    sites := return_sites(p, f);
    for sites  table_set(*e.labels, it, true);

    // Units in address order: a delay slot is its own unit only when
    // something jumps to it.
    units: [..] Unit;
    units.allocator = temp;
    for a: f.insns {
        if table_contains(*is_ds, a) && !table_contains(*e.labels, a)  continue;
        i := module_insn(m, a);
        u := Unit.{addr = a};
        if is_cti(i) && !table_contains(*is_ds, a) {
            u.is_cti = true;
            if i.kind == .CALL || i.kind == .CALLR || (i.kind == .BRANCH && i.conditional)  u.falls = a + 8;
        } else if is_cti(i) {
            // A CTI that is also some other CTI's delay slot: reported, not run.
            u.is_cti = true;
        } else {
            u.falls = a + 4;
        }
        array_add(*units, u);
    }
    // Where a unit falls to something that isn't next, jump there.
    for u, k: units {
        if !u.falls  continue;
        next := ifx k + 1 < units.count then units[k + 1].addr else 0;
        if next != u.falls && table_contains(*e.in_f, u.falls)  table_set(*e.labels, u.falls, true);
    }

    // Debug builds: every unit gets a label and a check, and the function a
    // resume switch over them (the debugger may set pc to any of them).
    emitted: [..] u32;
    emitted.allocator = temp;
    if p.debug  for units  table_set(*e.labels, it.addr, true);

    print_to_builder(b, "void %(Tk *t) {\n", func_name(f));
    if f.bad  print_to_builder(b, "    /* discovery stopped: % */\n", f.bad);
    // The return address on entry, for computed jumps that return.
    needs_entry_ra := p.debug;   // the debug resume returns through it too
    for a: f.insns {
        i := module_insn(m, a);
        if i.op == .JR && i.rs != REG_RA { needs_entry_ra = true; break; }
    }
    if needs_entry_ra  print_to_builder(b, "    u32 entry_ra = t->r[31];\n");
    if p.debug  print_to_builder(b, "    int dbg_far = 0; (void)entry_ra;\n");
    // A save state's resume (return_sites).
    if sites.count {
        print_to_builder(b, "    if (t->enter_pc) { u32 ep = t->enter_pc; t->enter_pc = 0;% switch (ep) {", ifx needs_entry_ra then " entry_ra = 1u;" else "");
        for sites  print_to_builder(b, " case %: goto %;", hexs(it), label(*e, it));
        print_to_builder(b, " } t->api->bad_jump(t, ep, %); return; }\n", hexs(f.start));
    }
    // Code is laid out in address order; a function can reach code below its
    // entry (seg_check 0x8004B834 jumps back to 0x80042458), so start at the entry.
    if units.count && units[0].addr != f.start  print_to_builder(b, "    goto %;\n", label(*e, f.start));
    k := 0;
    while k < units.count {
        u := units[k];
        a := u.addr;
        if table_contains(*e.labels, a)  print_to_builder(b, "%:;\n", label(*e, a));
        if p.debug { print_to_builder(b, "    TK_DBG(%);\n", hexs(a)); array_add(*emitted, a); }
        i := module_insn(m, a);
        stats.instructions += 1;
        if u.is_cti {
            if table_contains(*is_ds, a) && is_cti(i) {
                stats.cti_in_delay_slot += 1;
                print_to_builder(b, "    t->api->unsupported(t, TK_UNSUPPORTED_CTI_IN_DELAY_SLOT, %); return;\n", hexs(a));
            } else {
                s, _ := cti_stmt(*e, i);
                print_to_builder(b, "    %\n", s);
            }
        } else if i.kind == .LOAD && i.op != .LWL && i.op != .LWR && i.op != .LWC2 && i.rt != 0
                  && k + 1 < units.count && units[k + 1].addr == a + 4 && !table_contains(*e.labels, a + 4)
                  && (module_insn(m, a + 4).reads & reg_bit(i.rt)) && !table_contains(*is_ds, a) {
            // The next instruction reads the register the load writes: on
            // the R3000 it still sees the old value (load delay slot).
            n := module_insn(m, a + 4);
            if is_cti(n) {
                stats.load_delay_cti += 1;
                print_to_builder(b, "    % /* load delay into a branch, not modelled */\n", simple(*e, i));
            } else if n.op == .LWL || n.op == .LWR {
                print_to_builder(b, "    %\n", simple(*e, i));   // the pair bypasses the delay
            } else {
                stats.load_delay_fixed += 1;
                print_to_builder(b, "    { u32 ld = %; % ", load_expr(i), simple(*e, n));
                if !(n.writes & reg_bit(i.rt))  print_to_builder(b, "t->r[%] = ld; ", i.rt);
                print_to_builder(b, "}\n");
                stats.instructions += 1;
                // The next unit was consumed; keep its fall-through check.
                k += 1;
                u = units[k];
                a = u.addr;
            }
        } else {
            s := simple(*e, i);
            if s.count  print_to_builder(b, "    %\n", s);
        }
        // Fall-through to an address that isn't the next unit.
        if u.falls {
            next := ifx k + 1 < units.count then units[k + 1].addr else 0;
            if next != u.falls {
                if table_contains(*e.in_f, u.falls)  print_to_builder(b, "    goto %;\n", label(*e, u.falls));
                else print_to_builder(b, "    t->api->unsupported(t, TK_UNSUPPORTED_INSTRUCTION, %); return;\n", hexs(u.falls));
            }
        }
        k += 1;
    }
    if p.debug {
        print_to_builder(b, "L_dbg_resume:\n    switch (t->resume_pc) {\n");
        for emitted  print_to_builder(b, "    case %: goto %;\n", hexs(it), label(*e, it));
        // pc moved to another function's entry (a forcer's "call set_state
        // and come back to the epilogue"): call it, then go on at ra, as
        // the guest's jr ra would: here, or out of this function.
        print_to_builder(b, "    default:\n        if (dbg_far < 8 && tk_dcall(t, t->resume_pc)) { dbg_far += 1; if (t->r[31] == entry_ra) return; t->resume_pc = t->r[31]; goto L_dbg_resume; }\n");
        print_to_builder(b, "        t->api->bad_jump(t, t->resume_pc, %); return;\n    }\n", hexs(f.start));
    }
    print_to_builder(b, "}\n\n");
    stats.functions += 1;
}
