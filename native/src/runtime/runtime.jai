// Loading game.dll and running the recompiled game.
//
// P1: the native services aren't written yet, so every service the game
// asks for is reported and the run stops at the first one (the "first
// unhooked call"). The phases after P1 replace these reports with native
// implementations (docs/native-port.md).

Game_Dll :: struct {
    handle:      HMODULE;
    run:         #type (t: *Tk) #c_call;
    call:        #type (t: *Tk, addr: u32) #c_call;
    module_count: u32;
    module_names: [..] string;
    module_lbas:  [..] u32;
}

load_game_dll :: (path: string) -> Game_Dll, ok: bool, error: string {
    g: Game_Dll;
    g.handle = LoadLibraryW(wide_path(path));
    if !g.handle  return g, false, tprint("Couldn't load %: %", path, os_error_string());
    get :: (g: *Game_Dll, name: *u8) -> *void { return GetProcAddress(g.handle, name); }
    abi      := cast(#type () -> u32 #c_call) get(*g, "tk_abi_version");
    size_tk  := cast(#type () -> u32 #c_call) get(*g, "tk_sizeof_tk");
    size_api := cast(#type () -> u32 #c_call) get(*g, "tk_sizeof_api");
    count    := cast(#type () -> u32 #c_call) get(*g, "tk_module_count");
    name     := cast(#type (i: u32) -> *u8 #c_call) get(*g, "tk_module_name");
    lba      := cast(#type (i: u32) -> u32 #c_call) get(*g, "tk_module_lba");
    g.run    = cast(type_of(g.run)) get(*g, "tk_run");
    g.call   = cast(type_of(g.call)) get(*g, "tk_call");
    if !abi || !size_tk || !size_api || !count || !name || !lba || !g.run || !g.call
        return g, false, tprint("% isn't a game build of this version (missing exports)", path);
    if abi() != TK_ABI_VERSION || size_tk() != size_of(Tk) || size_api() != size_of(Tk_Api)
        return g, false, tprint("% was built for another runtime version; rebuild it", path);
    g.module_count = count();
    for i: 0..g.module_count - 1 {
        array_add(*g.module_names, copy_string(to_string(name(i))));
        array_add(*g.module_lbas, lba(i));
    }
    return g, true, "";
}

// --- The machine the game runs on ---

Runtime :: struct {
    tk:       Tk;
    api:      Tk_Api;
    hooks:    [..] #type (t: *Tk) #c_call;
    ram:      [] u8;
    scratch:  [] u8;
    game:     *Game_Dll;
    ctx:      #Context;
}

runtime: Runtime;   // the one machine; the services below are C callbacks and reach it through here

EXE_HEADER :: struct {
    magic:  [8] u8;
    _:      [8] u8;
    pc0:    u32;
    gp0:    u32;
    t_addr: u32;
    t_size: u32;
    d_addr: u32;
    d_size: u32;
    b_addr: u32;
    b_size: u32;
    s_addr: u32;
    s_size: u32;
}

STACK_TOP :: 0x801F_FF00;   // SYSTEM.CNF STACK (game-internals §1)

// Load SLPM_86.053 into RAM as the BIOS would and set up the registers.
runtime_init :: (vd: *Virtual_Disc, game: *Game_Dll) -> ok: bool, error: string {
    r := *runtime;
    r.ctx = context;
    r.game = game;
    r.ram = NewArray(2 * 1024 * 1024, u8);
    r.scratch = NewArray(1024, u8);

    entries, problem := iso_list(vd);
    if problem  return false, problem;
    exe := iso_find(entries, "SLPM_86.053");
    if !exe  return false, "SLPM_86.053 isn't on the disc";
    data, read_problem := vdisc_read_file(vd, exe.lba, exe.size);
    if read_problem  return false, read_problem;
    h := cast(*EXE_HEADER) data.data;
    if (h.t_addr & 0x1F_FFFF) + h.t_size > 2 * 1024 * 1024 || 0x800 + cast(s64) h.t_size > data.count
        return false, "SLPM_86.053 doesn't fit in RAM";
    memcpy(r.ram.data + (h.t_addr & 0x1F_FFFF), data.data + 0x800, h.t_size);
    if h.b_size  memset(r.ram.data + (h.b_addr & 0x1F_FFFF), 0, h.b_size);

    t := *r.tk;
    t.ram = r.ram.data;
    t.scratch = r.scratch.data;
    t.api = *r.api;
    t.overlay = -1;
    t.r[28] = h.gp0;
    sp := ifx h.s_addr then h.s_addr + h.s_size else STACK_TOP;
    t.r[29] = sp;
    t.r[30] = sp;

    a := *r.api;
    a.read        = svc_read;
    a.write       = svc_write;
    a.bios        = svc_bios;
    a.syscall     = svc_syscall;
    a.brk         = svc_break;
    a.mfc0        = svc_mfc0;
    a.mtc0        = svc_mtc0;
    a.rfe         = svc_rfe;
    a.gte_read    = svc_gte_read;
    a.gte_write   = svc_gte_write;
    a.gte_cmd     = svc_gte_cmd;
    a.bad_call    = svc_bad_call;
    a.bad_jump    = svc_bad_jump;
    a.unsupported = svc_unsupported;
    a.hook        = r.hooks.data;
    return true, "";
}

// Run the game on a thread with a large stack (guest calls are C calls).
GAME_STACK :: 256 * 1024 * 1024;

runtime_run :: () {
    proc :: (param: *void) -> u32 #c_call {
        runtime.game.run(*runtime.tk);
        push_context runtime.ctx { report_and_stop("The game's entry function returned", 0); }
        return 0;
    }
    thread := CreateThread(null, GAME_STACK, cast(*void) proc, null, STACK_SIZE_PARAM_IS_A_RESERVATION, null);
    if !thread { print("Couldn't start the game thread: %\n", os_error_string()); exit(1); }
    WaitForSingleObject(thread, INFINITE);
}

STACK_SIZE_PARAM_IS_A_RESERVATION :: 0x0001_0000;

// --- P1 services: report and stop ---

report_and_stop :: (what: string, pc: u32) {
    t := *runtime.tk;
    print("\n== Stopped: %\n", what);
    if pc  print("   at pc %\n", hex32(pc));
    print("   overlay %\n", ifx t.overlay > 0 && t.overlay < runtime.game.module_names.count then runtime.game.module_names[t.overlay] else "none");
    for 0..31 {
        name := REG_NAMES[it];
        print("   %:% %", name, ifx name.count < 4 then slice("    ", 0, 4 - name.count) else "", hex32(t.r[it]));
        if it % 4 == 3  print("\n");
    }
    print("   hi: %  lo: %\n", hex32(t.hi), hex32(t.lo));
    ExitProcess(3);
}

svc_read :: (t: *Tk, addr: u32, size: u32, pc: u32) -> u32 #c_call {
    push_context runtime.ctx { report_and_stop(tprint("read% from %", size * 8, hex32(addr)), pc); }
    return 0;
}
svc_write :: (t: *Tk, addr: u32, value: u32, size: u32, pc: u32) #c_call {
    push_context runtime.ctx { report_and_stop(tprint("write% of % to %", size * 8, hex32(value), hex32(addr)), pc); }
}
svc_bios :: (t: *Tk, vector: u32, pc: u32) #c_call {
    push_context runtime.ctx {
        n := t.r[9];
        report_and_stop(tprint("BIOS call %(%) %, called from %", formatInt(vector, base = 16), formatInt(n, base = 16, minimum_digits = 2),
                               bios_function_name(vector, n), hex32(t.r[31] - 8)), pc);
    }
}
svc_syscall :: (t: *Tk, code: u32, pc: u32) #c_call {
    push_context runtime.ctx { report_and_stop(tprint("syscall (a0 = %)", t.r[4]), pc); }
}
svc_break :: (t: *Tk, code: u32, pc: u32) #c_call {
    push_context runtime.ctx { report_and_stop(tprint("break %", code), pc); }
}
svc_mfc0 :: (t: *Tk, reg: u32, pc: u32) -> u32 #c_call {
    push_context runtime.ctx { report_and_stop(tprint("mfc0 $%", reg), pc); }
    return 0;
}
svc_mtc0 :: (t: *Tk, reg: u32, value: u32, pc: u32) #c_call {
    push_context runtime.ctx { report_and_stop(tprint("mtc0 $% = %", reg, hex32(value)), pc); }
}
svc_rfe :: (t: *Tk, pc: u32) #c_call {
    push_context runtime.ctx { report_and_stop("rfe", pc); }
}
svc_gte_read :: (t: *Tk, reg: u32, pc: u32) -> u32 #c_call {
    push_context runtime.ctx { report_and_stop(tprint("GTE read of register %", reg), pc); }
    return 0;
}
svc_gte_write :: (t: *Tk, reg: u32, value: u32, pc: u32) #c_call {
    push_context runtime.ctx { report_and_stop(tprint("GTE write of register %", reg), pc); }
}
svc_gte_cmd :: (t: *Tk, cmd: u32, pc: u32) #c_call {
    push_context runtime.ctx { report_and_stop(tprint("GTE command %", hex32(cmd)), pc); }
}
svc_bad_call :: (t: *Tk, target: u32, pc: u32) #c_call {
    push_context runtime.ctx { report_and_stop(tprint("indirect call to %, which isn't a known function", hex32(target)), pc); }
}
svc_bad_jump :: (t: *Tk, target: u32, pc: u32) #c_call {
    push_context runtime.ctx { report_and_stop(tprint("jump table index out of range (target %)", hex32(target)), pc); }
}
svc_unsupported :: (t: *Tk, what: u32, pc: u32) #c_call {
    push_context runtime.ctx {
        report_and_stop(ifx what == TK_UNSUPPORTED_CTI_IN_DELAY_SLOT then "a branch in a delay slot" else "code the recompiler didn't translate", pc);
    }
}
