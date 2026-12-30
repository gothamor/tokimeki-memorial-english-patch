// Tests for the recompiler: hand-assembled MIPS snippets, each covering one
// tricky R3000 rule, recompiled to C, compiled with clang into a DLL (game.dylib, game.so), run,
// and checked against the result the R3000 gives. Needs clang and lld-link
// (the launcher's download, PATH, or TKN_CLANG_DIR). Only the release
// script opts into skipping this test when no toolchain is installed.
//
//   jai native/tests/recomp_test.jai && native/tests/recomp_test.exe
//
// The snippets are written here, not taken from the game: no game code.

#load "../src/common.jai";

failures := 0;

expect :: (ok: bool, what: string, loc := #caller_location) {
    if ok  return;
    failures += 1;
    print("FAIL (line %): %\n", loc.line_number, what);
}

// --- A tiny assembler ---

ZERO :: 0; AT :: 1; V0 :: 2; V1 :: 3; A0 :: 4; A1 :: 5; A2 :: 6; T0 :: 8; T1 :: 9; T2 :: 10;
SP :: 29; RA :: 31;

BASE :: 0x8001_0000;

Asm :: struct {
    words:  [..] u32;
    labels: Table(string, u32);
    fixups: [..] Fixup;
}
Fixup :: struct { at: s64; label: string; kind: enum u8 { BRANCH; JUMP; WORD; HI; LO; }; }

here :: (a: *Asm) -> u32 { return BASE + cast(u32) (a.words.count * 4); }
mark :: (a: *Asm, name: string) { table_set(*a.labels, name, here(a)); }
emit :: (a: *Asm, w: u32) { array_add(*a.words, w); }

r_type :: (a: *Asm, fn: u32, rs: u32, rt: u32, rd: u32, sa: u32 = 0) { emit(a, (rs << 21) | (rt << 16) | (rd << 11) | (sa << 6) | fn); }
i_type :: (a: *Asm, op: u32, rs: u32, rt: u32, imm: s64) { emit(a, (op << 26) | (rs << 21) | (rt << 16) | (cast,no_check(u32) imm & 0xFFFF)); }

nop   :: (a: *Asm) { emit(a, 0); }
addiu :: (a: *Asm, rt: u32, rs: u32, imm: s64) { i_type(a, 0x09, rs, rt, imm); }
ori   :: (a: *Asm, rt: u32, rs: u32, imm: s64) { i_type(a, 0x0D, rs, rt, imm); }
slti  :: (a: *Asm, rt: u32, rs: u32, imm: s64) { i_type(a, 0x0A, rs, rt, imm); }
sltiu :: (a: *Asm, rt: u32, rs: u32, imm: s64) { i_type(a, 0x0B, rs, rt, imm); }
lui   :: (a: *Asm, rt: u32, imm: s64) { i_type(a, 0x0F, 0, rt, imm); }
lw    :: (a: *Asm, rt: u32, off: s64, rs: u32) { i_type(a, 0x23, rs, rt, off); }
sw    :: (a: *Asm, rt: u32, off: s64, rs: u32) { i_type(a, 0x2B, rs, rt, off); }
lwl   :: (a: *Asm, rt: u32, off: s64, rs: u32) { i_type(a, 0x22, rs, rt, off); }
lwr   :: (a: *Asm, rt: u32, off: s64, rs: u32) { i_type(a, 0x26, rs, rt, off); }
swl   :: (a: *Asm, rt: u32, off: s64, rs: u32) { i_type(a, 0x2A, rs, rt, off); }
swr   :: (a: *Asm, rt: u32, off: s64, rs: u32) { i_type(a, 0x2E, rs, rt, off); }
addu  :: (a: *Asm, rd: u32, rs: u32, rt: u32) { r_type(a, 0x21, rs, rt, rd); }
sll   :: (a: *Asm, rd: u32, rt: u32, sa: u32) { r_type(a, 0x00, 0, rt, rd, sa); }
sra   :: (a: *Asm, rd: u32, rt: u32, sa: u32) { r_type(a, 0x03, 0, rt, rd, sa); }
srav  :: (a: *Asm, rd: u32, rt: u32, rs: u32) { r_type(a, 0x07, rs, rt, rd); }
mult  :: (a: *Asm, rs: u32, rt: u32) { r_type(a, 0x18, rs, rt, 0); }
div   :: (a: *Asm, rs: u32, rt: u32) { r_type(a, 0x1A, rs, rt, 0); }
divu  :: (a: *Asm, rs: u32, rt: u32) { r_type(a, 0x1B, rs, rt, 0); }
mfhi  :: (a: *Asm, rd: u32) { r_type(a, 0x10, 0, 0, rd); }
mflo  :: (a: *Asm, rd: u32) { r_type(a, 0x12, 0, 0, rd); }
jr    :: (a: *Asm, rs: u32) { r_type(a, 0x08, rs, 0, 0); }
jalr  :: (a: *Asm, rs: u32) { r_type(a, 0x09, rs, 0, RA); }
beq   :: (a: *Asm, rs: u32, rt: u32, label: string) { array_add(*a.fixups, .{a.words.count, label, .BRANCH}); i_type(a, 0x04, rs, rt, 0); }
j_to  :: (a: *Asm, label: string) { array_add(*a.fixups, .{a.words.count, label, .JUMP}); emit(a, 0x02 << 26); }
jal   :: (a: *Asm, label: string) { array_add(*a.fixups, .{a.words.count, label, .JUMP}); emit(a, 0x03 << 26); }
word  :: (a: *Asm, label: string) { array_add(*a.fixups, .{a.words.count, label, .WORD}); emit(a, 0); }
lui_hi :: (a: *Asm, rt: u32, label: string) { array_add(*a.fixups, .{a.words.count, label, .HI}); lui(a, rt, 0); }
lo_of :: (a: *Asm, label: string) { array_add(*a.fixups, .{a.words.count, label, .LO}); }

link :: (a: *Asm) {
    for f: a.fixups {
        found, target := table_find(*a.labels, f.label);
        assert(found, "no label %", f.label);
        at := BASE + cast(u32) (f.at * 4);
        w := *a.words[f.at];
        if f.kind == {
          case .BRANCH; w.* |= ((target - at - 4) >> 2) & 0xFFFF;
          case .JUMP;   w.* |= (target >> 2) & 0x03FF_FFFF;
          case .WORD;   w.* = target;
          case .HI;     w.* |= ((target + 0x8000) >> 16) & 0xFFFF;
          case .LO;     w.* |= target & 0xFFFF;
        }
    }
}

// --- The snippets ---

assemble :: () -> Asm {
    a: Asm;
    // 1. A branch's condition is read before its delay slot runs.
    mark(*a, "branch");
    beq(*a, A0, ZERO, "branch_join");
    addiu(*a, A0, A0, 7);          // delay slot, always runs
    addiu(*a, V0, ZERO, 1);        // only when not taken
    mark(*a, "branch_join");
    jr(*a, RA);
    addu(*a, V0, V0, A0);          // delay slot of the return

    // 2. jal: the delay slot runs before the call; the caller resumes after it.
    mark(*a, "call");
    addiu(*a, SP, SP, -8);
    sw(*a, RA, 0, SP);
    jal(*a, "leaf");
    addiu(*a, A0, ZERO, 40);
    lw(*a, RA, 0, SP);
    jr(*a, RA);
    addiu(*a, SP, SP, 8);

    mark(*a, "leaf");
    jr(*a, RA);
    addiu(*a, V0, A0, 2);

    // 3. A GCC switch through a jump table.
    mark(*a, "switch");
    sltiu(*a, AT, A0, 3);
    beq(*a, AT, ZERO, "switch_default");
    sll(*a, A0, A0, 2);
    lui_hi(*a, AT, "table");
    addu(*a, AT, AT, A0);
    lo_of(*a, "table"); lw(*a, A0, 0, AT);
    nop(*a);
    jr(*a, A0);
    nop(*a);
    mark(*a, "case0"); jr(*a, RA); addiu(*a, V0, ZERO, 100);
    mark(*a, "case1"); jr(*a, RA); addiu(*a, V0, ZERO, 101);
    mark(*a, "case2"); jr(*a, RA); addiu(*a, V0, ZERO, 102);
    mark(*a, "switch_default"); jr(*a, RA); addiu(*a, V0, ZERO, 99);

    // 4. Unaligned access with lwl/lwr and swl/swr (a0 = buffer).
    mark(*a, "unaligned");
    lwr(*a, V0, 1, A0);
    lwl(*a, V0, 4, A0);
    swr(*a, A1, 9, A0);
    swl(*a, A1, 12, A0);
    jr(*a, RA);
    nop(*a);

    // 5. div/divu/mult, including the cases that would fault on x64.
    mark(*a, "div");   div(*a, A0, A1);   mflo(*a, V0); mfhi(*a, V1); jr(*a, RA); nop(*a);
    mark(*a, "divu");  divu(*a, A0, A1);  mflo(*a, V0); mfhi(*a, V1); jr(*a, RA); nop(*a);
    mark(*a, "mult");  mult(*a, A0, A1);  mflo(*a, V0); mfhi(*a, V1); jr(*a, RA); nop(*a);

    // 6. Sign-extended immediates in set-on-less-than.
    mark(*a, "slt");
    sltiu(*a, V0, A0, -1);
    slti(*a, V1, A0, -1);
    jr(*a, RA);
    nop(*a);

    // 7. Arithmetic shifts.
    mark(*a, "shifts");
    sra(*a, V0, A0, 4);
    srav(*a, V1, A0, A1);
    jr(*a, RA);
    nop(*a);

    // 8. The load delay slot: the next instruction sees the old value.
    mark(*a, "load_delay");
    lw(*a, V0, 0, A0);
    addu(*a, V1, V0, ZERO);
    jr(*a, RA);
    nop(*a);

    // 9. j to another function is a tail call.
    mark(*a, "tail");
    j_to(*a, "leaf");
    addiu(*a, A0, ZERO, 5);

    // 10. A BIOS call stub.
    mark(*a, "bios");
    addiu(*a, T2, ZERO, 0xA0);
    jr(*a, T2);
    addiu(*a, T1, ZERO, 0x2F);

    // 11. jalr through a register; the delay slot runs before the call.
    mark(*a, "indirect");
    addiu(*a, SP, SP, -8);
    sw(*a, RA, 0, SP);
    lui_hi(*a, T0, "leaf");
    lo_of(*a, "leaf"); addiu(*a, T0, T0, 0);
    jalr(*a, T0);
    addiu(*a, A0, ZERO, 1);
    lw(*a, RA, 0, SP);
    jr(*a, RA);
    addiu(*a, SP, SP, 8);

    // 12. A function whose entry jumps back to code placed before it (as the
    // patch's seg_check 0x8004B834 does into 0x80042458): it must still
    // start at its entry.
    mark(*a, "back_code");
    jr(*a, RA);
    addiu(*a, V0, V0, 5);
    mark(*a, "back");
    j_to(*a, "back_code");
    addiu(*a, V0, ZERO, 1);

    // 13. A return through a copy of ra (the patch's `expand`: move a0, ra
    // ... jr a0).
    mark(*a, "manual_return");
    addu(*a, A0, RA, ZERO);
    addiu(*a, V0, ZERO, 9);
    jr(*a, A0);
    nop(*a);

    // Data: the jump table and the test functions' addresses (a pointer
    // table, as the game's step machines are).
    mark(*a, "table");
    word(*a, "case0"); word(*a, "case1"); word(*a, "case2");
    for string.["call", "switch", "unaligned", "div", "divu", "mult", "slt", "shifts", "load_delay", "tail", "bios", "indirect", "back", "manual_return"]
        word(*a, it);
    link(*a);
    return a;
}

// --- Running them ---

bios_calls: [..] u32;

test_bios :: (t: *Tk, vector: u32, pc: u32) #c_call {
    push_context runtime.ctx { array_add(*bios_calls, (vector << 8) | t.r[9]); }
}

main :: () {
    explicit_dir := env("TKN_CLANG_DIR");
    tc, found := find_toolchain(explicit_dir);
    if !found {
        args := os_command_line_arguments();
        if !explicit_dir.count && args.count == 2 && args[1] == "--skip-if-unavailable" {
            print("SKIP: recomp_test requires a compiler and linker.\n");
            return;
        }
        print("FAIL: no build tools found (Windows: launcher download or clang.exe and lld-link.exe on PATH or in TKN_CLANG_DIR; macOS: the Command Line Tools; Linux: clang on PATH, or TKN_CLANG_DIR)\n");
        exit(1);
    }

    a := assemble();
    p := New(Program);
    m := New(Code_Module);
    m.name = "TEST"; m.prefix = "f"; m.base = BASE; m.words = a.words;
    array_add(*p.modules, m);
    _, entry := table_find(*a.labels, "branch");
    p.entry = entry;

    // One folder per CPU: on a Mac the arm64 and x86_64 builds run one after
    // the other (build_posix.sh), and the objects are only rebuilt when older
    // than their C, so a shared folder links the other CPU's objects.
    #if CPU == .ARM64  dir := copy_string(tprint("%/../.build/test/arm64", #filepath));
    else               dir := copy_string(tprint("%/../.build/test/x86_64", #filepath));
    r := recompile_program(p, .{build_dir = dir, toolchain = tc, jobs = 2});
    if !r.ok { print("FAIL: build: %\n", r.error); exit(1); }
    expect(r.stats.load_delay_fixed == 1, tprint("one load delay emitted exactly (got %)", r.stats.load_delay_fixed));
    expect(r.stats.bios_stubs == 1, "one BIOS stub");

    game, ok, error := load_game_dll(r.dll_path);
    if !ok { print("FAIL: %\n", error); exit(1); }

    runtime.ctx = context;
    runtime.game = *game;
    ram := NewArray(2 * 1024 * 1024, u8);
    scratch := NewArray(1024, u8);
    memcpy(ram.data + (BASE & 0x1F_FFFF), a.words.data, a.words.count * 4);   // code and data, as the loader would
    t := *runtime.tk;
    t.ram = ram.data; t.scratch = scratch.data; t.api = *runtime.api; t.overlay = -1;
    runtime.api.bios = test_bios;
    runtime.api.read = svc_read;  runtime.api.write = svc_write;
    runtime.api.bad_call = svc_bad_call; runtime.api.bad_jump = svc_bad_jump; runtime.api.unsupported = svc_unsupported;

    addr :: (name: string) -> u32 #expand { found, v := table_find(*a.labels, name); assert(found); return v; }
    call :: (name: string, a0: u32 = 0, a1: u32 = 0) #expand {
        for * t.r  it.* = 0;
        t.r[RA] = 0xDEAD_BEE8; t.r[SP] = 0x801F_FF00;
        t.r[A0] = a0; t.r[A1] = a1;
        game.call(t, addr(name));
    }

    call("branch", 0);
    expect(t.r[V0] == 7, tprint("taken branch: v0 = % (want 7)", t.r[V0]));
    call("branch", 3);
    expect(t.r[V0] == 11, tprint("untaken branch: v0 = % (want 11)", t.r[V0]));

    call("call");
    expect(t.r[V0] == 42, tprint("jal with its argument in the delay slot: v0 = %", t.r[V0]));
    expect(t.r[SP] == 0x801F_FF00 && t.r[RA] == 0xDEAD_BEE8, "stack and return address restored");

    for k: 0..3 {
        call("switch", cast(u32) k);
        want := ifx k < 3 then 100 + k else 99;
        expect(t.r[V0] == cast(u32) want, tprint("switch(%) = % (want %)", k, t.r[V0], want));
    }

    buf :u32: 0x8002_0000;
    for i: 0..15  ram[(buf & 0x1F_FFFF) + cast(u32) i] = cast(u8) ((0x11 * (i + 1)) & 0xFF);
    call("unaligned", buf, 0xAABB_CCDD);
    expect(t.r[V0] == 0x5544_3322, tprint("lwr/lwl unaligned load = %", hex32(t.r[V0])));
    b := ram.data + (buf & 0x1F_FFFF);
    expect(b[9] == 0xDD && b[10] == 0xCC && b[11] == 0xBB && b[12] == 0xAA && b[8] == 0x99 && b[13] == 0xEE,
           "swr/swl unaligned store");

    call("div", 7, 0);
    expect(t.r[V0] == 0xFFFF_FFFF && t.r[V1] == 7, "div 7 / 0");
    call("div", cast,no_check(u32) -7, 0);
    expect(t.r[V0] == 1 && t.r[V1] == cast,no_check(u32) -7, "div -7 / 0");
    call("div", 0x8000_0000, 0xFFFF_FFFF);
    expect(t.r[V0] == 0x8000_0000 && t.r[V1] == 0, "div INT_MIN / -1");
    call("div", cast,no_check(u32) -7, 2);
    expect(t.r[V0] == cast,no_check(u32) -3 && t.r[V1] == cast,no_check(u32) -1, "div -7 / 2 truncates");
    call("divu", 9, 0);
    expect(t.r[V0] == 0xFFFF_FFFF && t.r[V1] == 9, "divu 9 / 0");
    call("mult", cast,no_check(u32) -3, 5);
    expect(t.r[V0] == cast,no_check(u32) -15 && t.r[V1] == 0xFFFF_FFFF, "mult -3 * 5");

    call("slt", 5);
    expect(t.r[V0] == 1 && t.r[V1] == 0, "sltiu/slti with -1, a0 = 5");
    call("slt", 0xFFFF_FFFE);
    expect(t.r[V0] == 1 && t.r[V1] == 1, "sltiu/slti with -1, a0 = -2");

    call("shifts", 0x8000_0000, 33);
    expect(t.r[V0] == 0xF800_0000 && t.r[V1] == 0xC000_0000, "sra and srav (shift amount & 31)");

    (cast(*u32) (ram.data + (buf & 0x1F_FFFF))).* = 0x55;
    for * t.r  it.* = 0;
    t.r[V0] = 7; t.r[A0] = buf; t.r[RA] = 0xDEAD_BEE8;
    game.call(t, addr("load_delay"));
    expect(t.r[V1] == 7 && t.r[V0] == 0x55, tprint("load delay: v1 = % (want the old 7), v0 = %", t.r[V1], t.r[V0]));

    call("tail");
    expect(t.r[V0] == 7, "j to another function returns to our caller");

    call("bios");
    expect(bios_calls.count == 1 && bios_calls[0] == 0xA02F, "BIOS stub calls the bios service with A0(2F)");

    call("indirect");
    expect(t.r[V0] == 3 && t.r[RA] == 0xDEAD_BEE8, "jalr with its argument in the delay slot");

    call("manual_return");
    expect(t.r[V0] == 9, tprint("jr through a copy of ra returns: v0 = %", t.r[V0]));

    call("back");
    expect(t.r[V0] == 6, tprint("a function that jumps back before its entry starts at its entry: v0 = % (want 6)", t.r[V0]));

    if failures { print("% test(s) failed\n", failures); exit(1); }
    print("All recompiler tests passed.\n");
}
