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
    hook_names:   [..] string;
    code_hash:    string;       // what it was generated from (program_code_hash)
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
    hook_count := cast(#type () -> u32 #c_call) get(*g, "tk_hook_count");
    hook_name  := cast(#type (i: u32) -> *u8 #c_call) get(*g, "tk_hook_name");
    code_hash  := cast(#type () -> *u8 #c_call) get(*g, "tk_code_hash");
    g.run    = cast(type_of(g.run)) get(*g, "tk_run");
    g.call   = cast(type_of(g.call)) get(*g, "tk_call");
    if !abi || !size_tk || !size_api || !count || !name || !lba || !g.run || !g.call || !hook_count || !hook_name || !code_hash
        return g, false, tprint("% isn't a game build of this version (missing exports); rebuild it", path);
    g.code_hash = copy_string(to_string(code_hash()));
    if abi() != TK_ABI_VERSION || size_tk() != size_of(Tk) || size_api() != size_of(Tk_Api)
        return g, false, tprint("% was built for another runtime version; rebuild it", path);
    g.module_count = count();
    for i: 0..g.module_count - 1 {
        array_add(*g.module_names, copy_string(to_string(name(i))));
        array_add(*g.module_lbas, lba(i));
    }
    for i: 0..cast(s64) hook_count() - 1  array_add(*g.hook_names, copy_string(to_string(hook_name(cast(u32) i))));
    return g, true, "";
}

// --- The machine the game runs on ---

Runtime :: struct {
    tk:       Tk;
    api:      Tk_Api;
    hook_procs: [..] (t: *Tk);
    ram:      [] u8;
    scratch:  [] u8;
    game:     *Game_Dll;
    ctx:      #Context;          // the game thread's (its own temporary storage)
    main_ctx: #Context;          // the main (window) thread's
    game_temp: Temporary_Storage;
    bios:     Bios;
    mdec:     Mdec;
    libetc:   Libetc;
    screen:   Screen;
    screenshot_path: string;
    presses:  [..] Scripted_Press;   // tkn run --press
    shots:    [..] u32;              // tkn run --shots: frames to save
    dump_prims_frame: u32;           // tkn run --dump-prims
    dump_vram_frame: u32;            // tkn run --dump-vram (to <screenshot>_vram.png)
    dump_ram_frames: [..] u32;       // tkn run --dump-ram (to <screenshot>_ram_FRAME.bin; development, never commit)
    libcd:    Libcd;
    rcnt:     Root_Counters;
    memcards: Memcards;
    card_files: Card_Files;
    gpu:      Gpu;
    frame_prims: s64;     // primitives drawn in the last frame
    cop0:       [32] u32;
    gte:        Gte;
    log_stray:  bool;
    stack_top:  u64;     // --log-stray: list stray hardware accesses and go on
    stray_seen: Table(u32, bool);
    vd:       *Virtual_Disc;
    iso:      [..] Iso_Entry;
    trace_reads: bool;    // print every CdRead (the boot trace)
    max_frames: u32;      // headless runs stop after this many frames (0: no limit)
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
    r.main_ctx = context;
    // The game thread's own temporary storage: the main thread allocates from
    // its own while presenting and handling input.
    r.game_temp.data = alloc(1024 * 1024);
    r.game_temp.size = 1024 * 1024;
    r.ctx.temporary_storage = *r.game_temp;
    r.game = game;
    r.ram = NewArray(2 * 1024 * 1024, u8);
    r.scratch = NewArray(1024, u8);

    entries, problem := iso_list(vd);
    if problem  return false, problem;
    r.vd = vd;
    r.iso = entries;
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
    a.hook        = svc_hook;
    cards_ok, cards_error := memcards_init();
    if !cards_ok  return false, cards_error;
    gpu_init();
    screen_init();
    bind_hooks(game);
    return true, "";
}

// Called at every frame boundary (each vertical blank).
runtime_frame_hook :: () {
    r := *runtime;
    capture_display();   // before the record is cleared: the high-resolution renderer takes it
    r.frame_prims = r.gpu.prims.count;
    for r.dump_ram_frames  if it == r.libetc.vblanks && r.screenshot_path {
        stem := r.screenshot_path;
        if ends_with(stem, ".png")  stem = slice(stem, 0, stem.count - 4);
        write_entire_file(tprint("%_ram_%.bin", stem, it), r.ram.data, r.ram.count);
    }
    if r.dump_vram_frame && r.libetc.vblanks == r.dump_vram_frame && r.screenshot_path {
        stem := r.screenshot_path;
        if ends_with(stem, ".png")  stem = slice(stem, 0, stem.count - 4);
        save_vram(tprint("%_vram_%.png", stem, r.libetc.vblanks));
    }
    if r.dump_prims_frame && r.libetc.vblanks == r.dump_prims_frame {
        print("== frame %: % primitives (display % %, % x %)\n", r.libetc.vblanks, r.gpu.prims.count, r.gpu.disp.x, r.gpu.disp.y, r.gpu.disp.w, r.gpu.disp.h);
        for p: r.gpu.prims {
            if p.op != .PRIM {
                print("  %", p.op);
                for k: 0..5  print(" %", p.words[k]);
                print("\n");
                continue;
            }
            print("  [%]", formatInt(p.words[0] >> 24, base = 16, minimum_digits = 2));
            for k: 0..p.count - 1  print(" %", formatInt(p.words[k], base = 16, minimum_digits = 8));
            print("  tp % ofs % area % %\n", formatInt(p.texpage & 0xFFFF, base = 16), formatInt(p.offset & 0x3F_FFFF, base = 16),
                  formatInt(p.area_tl & 0xF_FFFF, base = 16), formatInt(p.area_br & 0xF_FFFF, base = 16));
        }
    }
    array_reset_keeping_memory(*r.gpu.prims);
    array_reset_keeping_memory(*r.gpu.load_data);
    push_context r.ctx { reset_temporary_storage(); }
    for r.shots  if it == r.libetc.vblanks && r.screenshot_path {
        stem := r.screenshot_path;
        if ends_with(stem, ".png")  stem = slice(stem, 0, stem.count - 4);
        save_screenshot(tprint("%_%.png", stem, formatInt(it, minimum_digits = 5)));
    }
    memcards_flush();
    spu_frame();
    pace_frame();
    update_pads();
    if r.screen.quit { memcards_flush(now = true); spu_write_wav(); ExitProcess(0); }
    if r.max_frames && r.libetc.vblanks >= r.max_frames {
        memcards_flush(now = true);
        spu_write_wav();
        print("\n== Ran % frames\n", r.libetc.vblanks);
        if r.screenshot_path  save_screenshot(r.screenshot_path);
        ExitProcess(0);
    }
}

// All of VRAM as an image (15-bit pixels shown as colors; development).
save_vram :: (path: string) {
    bgra := NewArray(VRAM_W * VRAM_H * 4, u8,, temp);
    for y: 0..VRAM_H - 1  for x: 0..VRAM_W - 1 {
        c := cast(u32) vram_at(x, y).*;
        r := c & 0x1F; g := (c >> 5) & 0x1F; b := (c >> 10) & 0x1F;
        o := (y * VRAM_W + x) * 4;
        bgra[o] = cast(u8) ((b << 3) | (b >> 2)); bgra[o + 1] = cast(u8) ((g << 3) | (g >> 2));
        bgra[o + 2] = cast(u8) ((r << 3) | (r >> 2)); bgra[o + 3] = 255;
    }
    if write_png_bgra(path, VRAM_W, VRAM_H, bgra)  print("Saved %\n", path);
}

save_screenshot :: (path: string) {
    s := *runtime.screen;
    f := *s.latest;
    bgra := NewArray(f.w * f.h * 4, u8,, temp);
    for y: 0..f.h - 1  memcpy(bgra.data + y * f.w * 4, f.pixels.data + y * FRAME_MAX_W, f.w * 4);
    if write_png_bgra(path, f.w, f.h, bgra)  print("Saved % (%x%)\n", path, f.w, f.h);
    else print("Couldn't write %\n", path);
}

// Run the game on a thread with a large stack (guest calls are C calls).
GAME_STACK :: 256 * 1024 * 1024;

runtime_start :: () -> HANDLE {
    proc :: (param: *void) -> u32 #c_call {
        guarantee: u32 = 256 * 1024;   // stack left for the crash report after an overflow
        SetThreadStackGuarantee(*guarantee);
        marker: u64;
        runtime.stack_top = cast(u64) *marker;
        runtime.game.run(*runtime.tk);
        push_context runtime.ctx { report_and_stop("The game's entry function returned", 0); }
        return 0;
    }
    install_crash_report();
    thread := CreateThread(null, GAME_STACK, cast(*void) proc, null, STACK_SIZE_PARAM_IS_A_RESERVATION, null);
    if !thread { print("Couldn't start the game thread: %\n", os_error_string()); exit(1); }
    return thread;
}

// With a window: the main thread draws while the game runs.
runtime_play :: () {
    runtime.screen.realtime = true;
    if !game_window_create("Tokimeki Memorial (English, native)") { print("Couldn't create the window\n"); exit(1); }
    if !present_init(game_window.hwnd) { print("Couldn't start Direct3D 11\n"); exit(1); }
    input_init(game_window.hwnd);
    audio_out_start();
    thread := runtime_start();
    while game_window_pump() {
        present_frame();
        reset_temporary_storage();
    }
    // The game thread writes changed memory cards at its next frame and ends
    // the process; give it a moment.
    runtime.screen.quit = true;
    WaitForSingleObject(thread, 3000);
    ExitProcess(0);
}

// Headless (development).
runtime_run :: () {
    thread := runtime_start();
    // Watchdog (development): if no frame passes for 5 seconds, show where
    // the game thread is, as offsets into game.dll; `llvm-symbolizer
    // --obj=game.dll 0xOFFSET` turns them into function names.
    last := runtime.libetc.vblanks;
    still := 0;
    while WaitForSingleObject(thread, 1000) == WAIT_TIMEOUT {
        if runtime.libetc.vblanks != last { last = runtime.libetc.vblanks; still = 0; continue; }
        still += 1;
        if still < 5  continue;
        SuspendThread(thread);
        storage: [size_of(CONTEXT) + 16] u8;   // CONTEXT must be 16-byte aligned
        cp := cast(*CONTEXT) ((cast(u64) storage.data + 15) & ~cast(u64) 15);
        c := cp;
        c.ContextFlags = CONTEXT_CONTROL;
        if !GetThreadContext(thread, c) { print("GetThreadContext failed: %\n", os_error_string()); ExitProcess(4); }
        base := cast(u64) runtime.game.handle;
        print("\n== No frame for 5 s (frame %). Game thread in game.dll at +0x%; return addresses on its stack:\n",
              runtime.libetc.vblanks, formatInt(c.Rip - base, base = 16));
        sp := cast(*u64) c.Rsp;
        found := 0;
        for 0..511 {
            v := sp[it];
            if v > base && v < base + 64 * 1024 * 1024 && found < 24 { print("  +0x%\n", formatInt(v - base, base = 16)); found += 1; }
        }
        // In the runtime itself: offsets into tkn.exe (llvm-symbolizer
        // --obj=tkn.exe with the image base 0x140000000 added).
        own := cast(u64) GetModuleHandleW(null);
        if c.Rip > own && c.Rip < own + 64 * 1024 * 1024 {
            print("   in tkn.exe at +0x%; tkn.exe return addresses:\n", formatInt(c.Rip - own, base = 16));
            found = 0;
            for 0..63 {
                v := sp[it];
                if v > own && v < own + 64 * 1024 * 1024 && found < 12 { print("  tkn +0x%\n", formatInt(v - own, base = 16)); found += 1; }
            }
        }
        print("   overlay %, v0 % a0 % ra %\n", runtime.tk.overlay, hex32(runtime.tk.r[2]), hex32(runtime.tk.r[4]), hex32(runtime.tk.r[31]));
        e := *runtime.libetc;
        print("   VSync calls by mode (<0, 0, 1, >1): % % % %; CdReads %; OT entries %\n", e.vsync_calls[0], e.vsync_calls[1], e.vsync_calls[2], e.vsync_calls[3], runtime.libcd.reads, runtime.gpu.packets);
        ExitProcess(4);
    }
}

STACK_SIZE_PARAM_IS_A_RESERVATION :: 0x0001_0000;

// A crash in the game's code (development): where, as offsets into
// game.dll for llvm-symbolizer (add the image base 0x180000000).
kernel32_crash :: #system_library "kernel32";
SetThreadStackGuarantee :: (size: *u32) -> s32 #foreign kernel32_crash;
AddVectoredExceptionHandler :: (first: u32, handler: LPTOP_LEVEL_EXCEPTION_FILTER) -> *void #foreign kernel32_crash;

install_crash_report :: () {
    handler :: (info: *EXCEPTION_POINTERS) -> s32 #c_call {
        code := info.ExceptionRecord.ExceptionCode;
        if code != 0xC000_0005 && code != 0xC000_001D && code != 0xC000_0094 && code != 0xC000_00FD  return EXCEPTION_CONTINUE_SEARCH;
        push_context runtime.ctx {
            base := cast(u64) runtime.game.handle;
            c := info.ContextRecord;
            print("\n== Crash 0x% at game.dll +0x% (frame %, stack depth % KB), reading/writing 0x%\n", formatInt(code, base = 16),
                  formatInt(c.Rip - base, base = 16), runtime.libetc.vblanks, (runtime.stack_top - c.Rsp) / 1024, formatInt(info.ExceptionRecord.ExceptionInformation[1], base = 16));
            sp := cast(*u64) c.Rsp;
            found := 0;
            for 0..255 {
                v := sp[it];
                if v > base && v < base + 64 * 1024 * 1024 && found < 16 { print("  +0x%\n", formatInt(v - base, base = 16)); found += 1; }
            }
            t := *runtime.tk;
            print("   v0 % a0 % a1 % sp % ra %\n", hex32(t.r[2]), hex32(t.r[4]), hex32(t.r[5]), hex32(t.r[29]), hex32(t.r[31]));
        }
        ExitProcess(5);
        return EXCEPTION_CONTINUE_SEARCH;
    }
    AddVectoredExceptionHandler(1, handler);
}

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

// A stray hardware access: a bug to fix by hooking the function that makes
// it. --log-stray (development only) lists each site once and goes on, reads
// giving 0, so one run finds them all.
stray_access :: (what: string, pc: u32) {
    if !runtime.log_stray { report_and_stop(what, pc); return; }
    if table_contains(*runtime.stray_seen, pc)  return;
    table_set(*runtime.stray_seen, pc, true);
    print("[stray] frame % pc %: %\n", runtime.libetc.vblanks, hex32(pc), what);
}

svc_read :: (t: *Tk, addr: u32, size: u32, pc: u32) -> u32 #c_call {
    push_context runtime.ctx { stray_access(tprint("read% from %", size * 8, hex32(addr)), pc); }
    return 0;
}
svc_write :: (t: *Tk, addr: u32, value: u32, size: u32, pc: u32) #c_call {
    push_context runtime.ctx { stray_access(tprint("write% of % to %", size * 8, hex32(value), hex32(addr)), pc); }
}
// syscall(a0): 1 EnterCriticalSection, 2 ExitCriticalSection. There are no
// interrupts to mask, so entering reports that they were enabled (1), as
// the kernel does when it disables them.
svc_syscall :: (t: *Tk, code: u32, pc: u32) #c_call {
    push_context runtime.ctx {
        if t.r[4] == {
          case 1; t.r[2] = 1;
          case 2; // nothing to restore
          case; report_and_stop(tprint("syscall (a0 = %)", t.r[4]), pc);
        }
    }
}
svc_break :: (t: *Tk, code: u32, pc: u32) #c_call {
    push_context runtime.ctx { report_and_stop(tprint("break %", code), pc); }
}
// COP0 is CPU state: its registers are kept as written (InitGeom sets SR's
// COP2-enable bit). Nothing else reads them back meaningfully.
svc_mfc0 :: (t: *Tk, reg: u32, pc: u32) -> u32 #c_call { return runtime.cop0[reg & 31]; }
svc_mtc0 :: (t: *Tk, reg: u32, value: u32, pc: u32) #c_call { runtime.cop0[reg & 31] = value; }
svc_rfe :: (t: *Tk, pc: u32) #c_call {
    push_context runtime.ctx { report_and_stop("rfe", pc); }
}
// GTE registers: 0-31 data, 32-63 control. Kept as written for now; the
// GTE's commands (and the registers whose reads are computed) come with the
// native GTE.
svc_gte_read :: (t: *Tk, reg: u32, pc: u32) -> u32 #c_call {
    v: u32;
    push_context runtime.ctx { v = gte_read(*runtime.gte, reg & 63); }
    return v;
}
svc_gte_write :: (t: *Tk, reg: u32, value: u32, pc: u32) #c_call {
    push_context runtime.ctx { gte_write(*runtime.gte, reg & 63, value); }
}
svc_gte_cmd :: (t: *Tk, cmd: u32, pc: u32) #c_call {
    push_context runtime.ctx {
        if !gte_command(*runtime.gte, cmd)  report_and_stop(tprint("GTE command % isn't a GTE operation", hex32(cmd)), pc);
    }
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
