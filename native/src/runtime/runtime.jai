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
    cont:        #type (t: *Tk, pc: u32) #c_call;   // tk_continue: a save state's resume
    module_count: u32;
    module_names: [..] string;
    module_lbas:  [..] u32;
    hook_names:   [..] string;
    code_hash:    string;       // what it was generated from (program_code_hash)
}

load_game_dll :: (path: string) -> Game_Dll, ok: bool, error: string {
    g: Game_Dll;
    g.handle = library_open(path);
    if !g.handle  return g, false, tprint("Couldn't load %: %", path, library_error());
    get :: (g: *Game_Dll, name: *u8) -> *void { return library_symbol(g.handle, name); }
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
    g.cont   = cast(type_of(g.cont)) get(*g, "tk_continue");
    // A rejected DLL is unloaded, so it can be rebuilt in place.
    if !abi || !size_tk || !size_api || !count || !name || !lba || !g.run || !g.call || !g.cont || !hook_count || !hook_name || !code_hash {
        library_close(g.handle);
        return g, false, tprint("% isn't a game build of this version (missing exports); rebuild it", path);
    }
    g.code_hash = copy_string(to_string(code_hash()));
    if abi() != TK_ABI_VERSION || size_tk() != size_of(Tk) || size_api() != size_of(Tk_Api) {
        library_close(g.handle);
        return g, false, tprint("% was built for another runtime version; rebuild it", path);
    }
    g.module_count = count();
    for i: 0..g.module_count - 1 {
        array_add(*g.module_names, copy_string(to_string(name(i))));
        array_add(*g.module_lbas, lba(i));
    }
    for i: 0..cast(s64) hook_count() - 1  array_add(*g.hook_names, copy_string(to_string(hook_name(cast(u32) i))));
    return g, true, "";
}

// The game's library: game.dll on Windows, game.dylib on macOS.
#if OS == .WINDOWS {
    library_open   :: (path: string) -> HMODULE { return LoadLibraryW(wide_path(path)); }
    library_symbol :: (library: HMODULE, name: *u8) -> *void { return GetProcAddress(library, name); }
    library_close  :: (library: HMODULE) { FreeLibrary(library); }
    library_error  :: () -> string { return os_error_string(); }
} else {
    library_open   :: (path: string) -> HMODULE { return dlopen(temp_c_string(path), RTLD_NOW | RTLD_LOCAL); }
    library_symbol :: (library: HMODULE, name: *u8) -> *void { return dlsym(library, name); }
    library_close  :: (library: HMODULE) { dlclose(library); }
    library_error  :: () -> string { e := dlerror(); return ifx e then copy_temporary_string(to_string(e)) else "unknown error"; }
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
    screen:   Screen_State;
    screenshot_path: string;
    screenshot_dir:  string;       // tkn play --screenshots: F10 saves there
    screenshot_count: s64;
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
    game_thread: HANDLE;  // the game's thread (a save state's load starts a new one)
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
    a.debug       = svc_debug;
    a.watch       = svc_watch;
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
    capture_display();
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
    push_context r.ctx { reset_temporary_storage(); }
    for r.shots  if it == r.libetc.vblanks && r.screenshot_path {
        stem := r.screenshot_path;
        if ends_with(stem, ".png")  stem = slice(stem, 0, stem.count - 4);
        save_screenshot(tprint("%_%.png", stem, formatInt(it, minimum_digits = 5)));
    }
    memcards_flush();
    debugger_frame();
    spu_frame();
    pace_frame();
    // The settings page (Esc, render/overlay.jai) pauses the game here,
    // between frames; the sound runs dry and the pads are left alone.
    if r.screen.menu_open {
        r.screen.paused = true;
        while r.screen.menu_open && !r.screen.quit  sleep_milliseconds(5);
        r.screen.paused = false;
        r.screen.next_tick = 0;   // pace from now on
        pacing_drain();
    }
    update_pads();
    if r.screen.quit { memcards_flush(now = true); spu_write_wav(); game_allow_foreground(); ExitProcess(0); }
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

// From the start, or (resume_pc) going on from a save state's VSync
// (states.jai: game.dll's tk_continue).
runtime_start :: (resume_pc: u32 = 0) -> HANDLE {
    proc :: (param: *void) -> u32 #c_call {
        #if OS == .WINDOWS {
            guarantee: u32 = 256 * 1024;   // stack left for the crash report after an overflow
            SetThreadStackGuarantee(*guarantee);
        }
        marker: u64;
        runtime.stack_top = cast(u64) *marker;
        pc := cast(u32) cast(u64) param;
        if pc  runtime.game.cont(*runtime.tk, pc);
        else   runtime.game.run(*runtime.tk);
        push_context runtime.ctx { report_and_stop("The game's entry function returned", 0); }
        return 0;
    }
    if !resume_pc  install_crash_report();
    thread := CreateThread(null, GAME_STACK, cast(*void) proc, cast(*void) cast(u64) resume_pc, STACK_SIZE_PARAM_IS_A_RESERVATION, null);
    if !thread { print("Couldn't start the game thread: %\n", os_error_string()); exit(1); }
    runtime.game_thread = thread;
    return thread;
}

// With a window: the main thread draws while the game runs.
runtime_play :: () {
    runtime.screen.realtime = true;
    if !game_window_create("Tokimeki Memorial (English, native)") { print("Couldn't create the window\n"); exit(1); }
    if !present_init(game_window.hwnd) { print("Couldn't start Direct3D 11\n"); exit(1); }
    input_init(game_window.hwnd);
    audio_out_start();
    runtime_start();
    last := runtime.libetc.vblanks;
    last_change := current_time_monotonic();
    reported := false;
    beam_crt_frame: s64 = -1;
    while game_window_pump() {
        state_poll();
        // The settings page reads the gamepads while the game is paused.
        if runtime.screen.paused  overlay_pad(input_buttons());
        // A hidden window's Present returns at once (occluded): draw nothing
        // and pump messages about once a frame instead of spinning.
        if runtime.screen.hidden  sleep_milliseconds(8);
        else if beam_wanted() && runtime.screen.fast == 0 {
            // The CRT beam simulator: every refresh, its band of the CRT
            // frame; on the blank where a CRT frame starts, the game's frame
            // for it first (render/pacing.jai, beam.hlsl).
            pacing_wait_refresh();
            crt_frame_now := pacing.crt_frames;
            raster := pacing.raster;
            if crt_frame_now != beam_crt_frame { pacing_wait_frame(); beam_crt_frame = crt_frame_now; }
            present_frame(cast(float) pacing.beam_fph, cast(float) raster);
        } else {
            // Following the display, or on a variable-refresh display: the
            // game's next frame decides when to present (render/pacing.jai).
            pacing_wait_frame();
            present_frame();
        }
        reset_temporary_storage();
        // A stall (development): no frame for 5 s while no debugger holds the
        // game and the settings page isn't open.
        if runtime.libetc.vblanks != last || debugger.stopped || runtime.screen.menu_open {
            last = runtime.libetc.vblanks; last_change = current_time_monotonic(); reported = false;
        } else if !reported && to_seconds(current_time_monotonic() - last_change) >= 5 {
            report_stall(runtime.game_thread);
            reported = true;
        }
    }
    // The game thread writes changed memory cards at its next frame and ends
    // the process; give it a moment.
    runtime.screen.quit = true;
    game_allow_foreground();
    WaitForSingleObject(runtime.game_thread, 3000);
    ExitProcess(0);
}

// Headless (development).
runtime_run :: () {
    runtime_start();
    // Watchdog (development): if no frame passes for 5 seconds, show where
    // the game thread is, as offsets into game.dll; `llvm-symbolizer
    // --obj=game.dll 0xOFFSET` turns them into function names.
    last := runtime.libetc.vblanks;
    still := 0;
    while WaitForSingleObject(runtime.game_thread, 1000) == WAIT_TIMEOUT {
        if runtime.libetc.vblanks != last { last = runtime.libetc.vblanks; still = 0; continue; }
        still += 1;
        if still < 5  continue;
        report_stall(runtime.game_thread);
        ExitProcess(4);
    }
}

STACK_SIZE_PARAM_IS_A_RESERVATION :: 0x0001_0000;

#if OS == .WINDOWS {
// Where the game thread is when no frame has passed for 5 s: offsets into
// game.dll (and tkn.exe) for llvm-symbolizer.
report_stall :: (thread: HANDLE) {
    SuspendThread(thread);
    storage: [size_of(CONTEXT) + 16] u8;   // CONTEXT must be 16-byte aligned
    cp := cast(*CONTEXT) ((cast(u64) storage.data + 15) & ~cast(u64) 15);
    c := cp;
    c.ContextFlags = CONTEXT_CONTROL;
    if !GetThreadContext(thread, c) { print("GetThreadContext failed: %\n", os_error_string()); ResumeThread(thread); return; }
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
    ResumeThread(thread);
}

// A crash (development): where, as offsets into game.dll and tkn.exe for
// llvm-symbolizer (add the image bases 0x180000000, 0x140000000).
//
// The vectored handler sees every exception of every thread first, before
// the code that raised it. Drivers and system DLLs may raise access
// violations they handle themselves, so a fault inside another module (not
// on the game thread) goes on to its own handlers, and if none takes it,
// to the unhandled exception filter; faults in tkn.exe, game.dll, on the
// game thread or in memory no module holds are reported here. Outside the
// game thread the report uses no context (crash_report_raw): it used to
// print through the game thread's context from other threads, which
// crashed the report itself.
kernel32_crash :: #system_library "kernel32";
SetThreadStackGuarantee :: (size: *u32) -> s32 #foreign kernel32_crash;
AddVectoredExceptionHandler :: (first: u32, handler: LPTOP_LEVEL_EXCEPTION_FILTER) -> *void #foreign kernel32_crash;
SetUnhandledExceptionFilter_ :: (filter: LPTOP_LEVEL_EXCEPTION_FILTER) -> *void #foreign kernel32_crash "SetUnhandledExceptionFilter";
GetModuleHandleExW_ :: (flags: u32, address: *void, module: *HANDLE) -> s32 #foreign kernel32_crash "GetModuleHandleExW";
GetModuleFileNameA_ :: (module: HANDLE, name: *u8, size: u32) -> u32 #foreign kernel32_crash "GetModuleFileNameA";
GetCurrentThreadStackLimits_ :: (low: *u64, high: *u64) #foreign kernel32_crash "GetCurrentThreadStackLimits";
GetStdHandle_ :: (which: u32) -> HANDLE #foreign kernel32_crash "GetStdHandle";
WriteFile_crash :: (file: HANDLE, data: *void, size: u32, written: *u32, overlapped: *void) -> s32 #foreign kernel32_crash "WriteFile";

crash_main_thread: u32;   // the window thread (install_crash_report runs on it)
crash_reporting: s32;     // set while a report is written: a fault inside it just exits

// The module holding an address (0 for none: JIT code, freed memory).
module_of :: (address: u64) -> u64 #c_call {
    h: HANDLE;
    if !GetModuleHandleExW_(0x4 /* FROM_ADDRESS */ | 0x2 /* UNCHANGED_REFCOUNT */, cast(*void) address, *h)  return 0;
    return cast(u64) h;
}

// Context-free output for reports from any thread: no allocation, no
// shared temporary storage.
crash_out :: (s: string) #c_call {
    written: u32;
    WriteFile_crash(GetStdHandle_(0xFFFF_FFF5 /* STD_OUTPUT_HANDLE */), s.data, cast(u32) s.count, *written, null);
}

crash_num :: (v: u64, radix: u64) #c_call {
    DIGITS :: "0123456789abcdef";
    buf: [24] u8;
    k := 24;
    x := v;
    while true {
        k -= 1;
        (buf.data + k).* = (DIGITS.data + x % radix).*;
        x /= radix;
        if !x || k == 2  break;
    }
    if radix == 16 { k -= 2; (buf.data + k).* = #char "0"; (buf.data + k + 1).* = #char "x"; }
    s: string;
    s.data = buf.data + k; s.count = 24 - k;
    crash_out(s);
}

MEMORY_BASIC_INFORMATION_ :: struct {
    base: u64; allocation_base: u64; allocation_protect: u32; partition: u16; _: u16;
    region_size: u64; state: u32; protect: u32; type: u32; _2: u32;
}
VirtualQuery_ :: (address: *void, info: *MEMORY_BASIC_INFORMATION_, size: u64) -> u64 #foreign kernel32_crash "VirtualQuery";
ntdll_crash :: #system_library "ntdll";
NtQueryInformationThread_ :: (thread: HANDLE, class: u32, info: *void, size: u32, returned: *u32) -> s32 #foreign ntdll_crash "NtQueryInformationThread";
GetCurrentThread_ :: () -> HANDLE #foreign kernel32_crash "GetCurrentThread";

// "name.dll +0x1234", or outside any module the memory's allocation (base,
// type 0x20000 private / 0x40000 mapped, protection).
crash_where :: (address: u64) #c_call {
    m := module_of(address);
    if !m {
        crash_num(address, 16);
        mbi: MEMORY_BASIC_INFORMATION_;
        if VirtualQuery_(cast(*void) address, *mbi, size_of(MEMORY_BASIC_INFORMATION_)) {
            crash_out(" [allocation "); crash_num(mbi.allocation_base, 16);
            crash_out(" type "); crash_num(mbi.type, 16);
            crash_out(" protect "); crash_num(mbi.protect, 16); crash_out("]");
        }
        return;
    }
    path: [260] u8;
    n := cast(s64) GetModuleFileNameA_(cast(HANDLE) m, path.data, path.count);
    start := 0;
    for i: 0..n - 1  if (path.data + i).* == #char "\\"  start = i + 1;
    name: string;
    name.data = path.data + start; name.count = n - start;
    crash_out(name); crash_out(" +"); crash_num(address - m, 16);
}

// A crash outside the game thread, reported without the runtime's contexts.
crash_report_raw :: (info: *EXCEPTION_POINTERS, what: string) #c_call {
    if crash_reporting  ExitProcess(5);
    crash_reporting = 1;
    c := info.ContextRecord;
    base := cast(u64) runtime.game.handle;
    own := module_of(cast(u64) cast(*void) crash_report_raw);
    thread := GetCurrentThreadId();
    crash_out("\n== "); crash_out(what); crash_out(" "); crash_num(info.ExceptionRecord.ExceptionCode, 16);
    crash_out(" at "); crash_where(c.Rip);
    crash_out(" (frame "); crash_num(runtime.libetc.vblanks, 10);
    crash_out(ifx thread == crash_main_thread then ", main thread" else ", thread "); if thread != crash_main_thread  crash_num(thread, 10);
    start: u64;   // ThreadQuerySetWin32StartAddress: who made the thread
    if thread != crash_main_thread && NtQueryInformationThread_(GetCurrentThread_(), 9, *start, 8, null) >= 0 { crash_out(", started at "); crash_where(start); }
    crash_out("), reading/writing "); crash_num(info.ExceptionRecord.ExceptionInformation[1], 16); crash_out("\n");
    // Return addresses in our modules, within this thread's own stack.
    low, high: u64;
    GetCurrentThreadStackLimits_(*low, *high);
    found := 0;
    p := c.Rsp & ~7;
    if p < low || p >= high  return;
    while p + 8 <= high && p < c.Rsp + 8 * 2048 && found < 16 {
        v := (cast(*u64) p).*;
        m := ifx (base && v > base && v < base + 64 * 1024 * 1024) || (v > own && v < own + 64 * 1024 * 1024) then module_of(v) else 0;
        if m && m == base { crash_out("  +"); crash_num(v - base, 16); crash_out("\n"); found += 1; }
        else if m && m == own { crash_out("  tkn +"); crash_num(v - own, 16); crash_out("\n"); found += 1; }
        p += 8;
    }
}

install_crash_report :: () {
    crash_main_thread = GetCurrentThreadId();
    filter :: (info: *EXCEPTION_POINTERS) -> s32 #c_call {
        crash_report_raw(info, "Unhandled exception");
        ExitProcess(5);
        return EXCEPTION_CONTINUE_SEARCH;
    }
    handler :: (info: *EXCEPTION_POINTERS) -> s32 #c_call {
        code := info.ExceptionRecord.ExceptionCode;
        if code != 0xC000_0005 && code != 0xC000_001D && code != 0xC000_0094 && code != 0xC000_00FD  return EXCEPTION_CONTINUE_SEARCH;
        c := info.ContextRecord;
        on_game := c.Rsp <= runtime.stack_top && c.Rsp > runtime.stack_top - GAME_STACK;
        // Another thread's exception is its own code's business: drivers
        // (nvwgf2umx.dll's threads) raise and handle access violations
        // while probing memory, on stacks too small for a report. Their
        // own handlers run after this one; a crash nobody handles reaches
        // the filter above, which reports it.
        if !on_game  return EXCEPTION_CONTINUE_SEARCH;
        push_context runtime.ctx {   // the game thread: its own context
            base := cast(u64) runtime.game.handle;
            own := cast(u64) GetModuleHandleW(null);
            where := ifx c.Rip > base && c.Rip < base + 64 * 1024 * 1024 then tprint("game.dll +0x%", formatInt(c.Rip - base, base = 16))
                     else ifx c.Rip > own && c.Rip < own + 64 * 1024 * 1024 then tprint("tkn.exe +0x%", formatInt(c.Rip - own, base = 16))
                     else tprint("0x%", formatInt(c.Rip, base = 16));
            print("\n== Crash 0x% at % (frame %, game thread, stack depth % KB), reading/writing 0x%\n", formatInt(code, base = 16), where,
                  runtime.libetc.vblanks, (runtime.stack_top - c.Rsp) / 1024, formatInt(info.ExceptionRecord.ExceptionInformation[1], base = 16));
            // Return addresses: game.dll (image base 0x180000000) and tkn.exe
            // (0x140000000) offsets, for llvm-symbolizer.
            sp := cast(*u64) c.Rsp;
            found := 0;
            for 0..511 {
                v := sp[it];
                if v > base && v < base + 64 * 1024 * 1024 && found < 16 { print("  +0x%\n", formatInt(v - base, base = 16)); found += 1; }
                else if v > own && v < own + 64 * 1024 * 1024 && found < 16 { print("  tkn +0x%\n", formatInt(v - own, base = 16)); found += 1; }
            }
            t := *runtime.tk;
            print("   v0 % a0 % a1 % sp % ra %\n", hex32(t.r[2]), hex32(t.r[4]), hex32(t.r[5]), hex32(t.r[29]), hex32(t.r[31]));
        }
        ExitProcess(5);
        return EXCEPTION_CONTINUE_SEARCH;
    }
    AddVectoredExceptionHandler(1, handler);
    SetUnhandledExceptionFilter_(filter);
}
} else {
    // macOS: not yet (NEXT_STEPS.md, macOS M4: thread_get_state for the
    // stall, sigaction and sigaltstack for crashes).
    report_stall :: (thread: HANDLE) {
        print("\n== No frame for 5 s (frame %); overlay %, v0 % a0 % ra %\n", runtime.libetc.vblanks, runtime.tk.overlay,
              hex32(runtime.tk.r[2]), hex32(runtime.tk.r[4]), hex32(runtime.tk.r[31]));
    }
    install_crash_report :: () {}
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
