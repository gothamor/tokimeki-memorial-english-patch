// Save states (docs/native-port.md "Save states"): the save state key (F2)
// keeps the game exactly as it is in the chosen slot, the load state key
// (F3) brings it back, F6/F7 choose the slot (Controls ▸ Hotkeys).
//
// What a state holds: the guest machine (registers, RAM, scratchpad, COP0,
// the GTE) and every native library's state (the BIOS's events and pads,
// libetc's callbacks and frame count, the root counters, libcd and the CD
// audio stream, the MDEC, the GPU's VRAM and display, the sound chip with
// its sound RAM, the open memory card files) and the last frame (shown at
// once after loading, and the slot's picture). Not the memory cards: a
// state never changes the player's saves.
//
// Where the game is: a state is taken and loaded only at the end of
// VSync (libetc.jai's hle_vsync), when the game called it from its own
// code (not from a callback the runtime called). The recompiled code keeps
// the guest's whole call chain in the guest's registers and RAM: each
// function saved its return address on the guest's stack. Loading a state
// ends the game thread (its native stack belongs to the chain being left)
// and starts a new one in game.dll's tk_continue, which enters the
// function holding the saved return address at that address (the
// recompiler's return sites, emit_c.jai) and, as each function returns,
// its caller at r31, up to the game's main loop.
//
// Files: SAVES/states/slot_N.tks (beside the memory cards), a header and
// named sections. A state fits only the game.dll it was made with (its
// code hash is in the header) and this runtime's layouts (each section's
// size is checked).

State_Request :: enum u8 { NONE; SAVE; LOAD; }

STATE_MAGIC   :: "TKSTATE1";
STATE_VERSION :: 1;

State_Header :: struct {
    magic:     [8] u8;
    version:   u32;
    resume_pc: u32;      // where the game goes on: the return address of its VSync call
    vblanks:   u32;
    sections:  u32;
    saved_at:  u64;      // FILETIME (UTC)
    frame_w, frame_h: s32;
    code_hash: [64] u8;  // game.dll's (Game_Dll.code_hash)
}

states: struct {
    lock:     Mutex;
    inited:   bool;
    request:  State_Request;   // from the window thread, taken at the next VSync
    slot:     s32;
    depth:    s32;             // call_guest's nesting: states only at 0
    // What happened, for the window thread to show (state_poll).
    note_title, note_value: string;
    note_ready: bool;
};

// A hotkey that acts once per press (the window procedure; fast-forward
// is read while held instead).
hotkey_pressed :: (h: Hotkey) {
    if h == {
      case .PREV_SLOT;  state_slot_step(-1);
      case .NEXT_SLOT;  state_slot_step(1);
      case .SAVE_STATE; state_request(.SAVE);
      case .LOAD_STATE; state_request(.LOAD);
    }
}

state_slot_step :: (delta: s32) {
    s := *game_settings;
    s.state_slot = (s.state_slot - 1 + delta + STATE_SLOTS) % STATE_SLOTS + 1;
    info := state_slot_info(s.state_slot);
    game_notify(tprint("Slot %", s.state_slot), ifx info.exists then tprint("Saved %", state_time_text(info.saved_at)) else "Empty");
    game_settings_save();
}

// The window thread: save or load at the game's next VSync.
state_request :: (what: State_Request) {
    state_init();
    if !runtime.memcards.saves_dir.count { game_notify("Save states", "No saves folder"); return; }
    if debugger.attached { game_notify("Save states", "Not while a debugger is attached"); return; }
    lock(*states.lock);
    states.request = what;
    states.slot = game_settings.state_slot;
    unlock(*states.lock);
}

// The window thread, once a loop: show what the game thread did.
state_poll :: () {
    if !states.inited || !states.note_ready  return;
    lock(*states.lock);
    game_notify(states.note_title, states.note_value);
    states.note_ready = false;
    unlock(*states.lock);
}

state_path :: (slot: s32) -> string { return state_path(slot, runtime.memcards.saves_dir); }

state_path :: (slot: s32, saves_dir: string) -> string {
    return tprint("%/states/slot_%.tks", saves_dir, slot);
}

State_Slot_Info :: struct { exists: bool; saved_at: u64; }

state_slot_info :: (slot: s32) -> State_Slot_Info {
    info: State_Slot_Info;
    if !runtime.memcards.saves_dir.count  return info;
    f, ok := file_open(state_path(slot), log_errors = false);
    if !ok  return info;
    defer file_close(*f);
    h: State_Header;
    read_ok, bytes := file_read(f, *h, size_of(State_Header));
    if !read_ok || bytes != size_of(State_Header)  return info;
    if memcmp(h.magic.data, STATE_MAGIC.data, 8) != 0  return info;
    info.exists = true;
    info.saved_at = h.saved_at;
    return info;
}

// For both Memory Albums. Like a load, check the actual
// frame section before using it. A valid state can have no picture yet.
State_Preview :: struct {
    exists:   bool;
    problem:  string;
    saved_at: u64;
    w, h:     s32;
    rgba:     [] u8;   // temporary, copied by renderer_create_image
}

state_preview :: (slot: s32) -> State_Preview {
    return state_preview_at(slot, runtime.memcards.saves_dir, runtime.game.code_hash);
}

// Desktop previews use the checked disc's expected build, without a running game.
state_preview_at :: (slot: s32, saves_dir: string, code_hash: string) -> State_Preview {
    if !saves_dir.count  return .{problem = "No saves folder"};
    path := state_path(slot, saves_dir);
    data, ok := read_entire_file(path, log_errors = false);
    if !ok {
        if file_exists(path)  return .{exists = true, problem = "Can't read this state"};
        return .{};
    }
    defer free(data);
    found: Table(string, [] u8);
    valid, problem := state_check(data, *found, code_hash);
    if !valid  return .{exists = true, problem = problem};
    h := cast(*State_Header) data.data;
    size := cast(*Frame_Size) section(*found, "frame_size").data;
    frame := section(*found, "frame");
    rgba := NewArray(frame.count, u8,, temp);
    // capture_display stores BGRA. The blank display uses zero for black.
    for i: 0..frame.count / 4 - 1 {
        p := i * 4;
        rgba[p] = frame[p + 2];
        rgba[p + 1] = frame[p + 1];
        rgba[p + 2] = frame[p];
        rgba[p + 3] = 255;
    }
    return .{exists = true, saved_at = h.saved_at, w = size.w, h = size.h, rgba = rgba};
}

// "12/3 21:40" in local time, with the year and seconds on the enlargement.
state_time_text :: (filetime: u64, full := false) -> string {
    year, month, day, hour, minute: s64;
    #if OS == .WINDOWS {
        utc, local: SYSTEMTIME_;
        ft := filetime;
        if !FileTimeToSystemTime_(*ft, *utc) || !SystemTimeToTzSpecificLocalTime_(null, *utc, *local)  return "";
        year, month, day, hour, minute = local.year, local.month, local.day, local.hour, local.minute;
    } else {
        ok: bool;
        ok, year, month, day, hour, minute = filetime_to_local(filetime);   // platform/win32_posix.jai
        if !ok  return "";
    }
    mm := formatInt(minute, minimum_digits = 2);
    if full {
        ss := formatInt((filetime / 10_000_000) % 60, minimum_digits = 2);
        return tprint("%/%/%  %:%:%", month, day, year, hour, mm, ss);
    }
    return tprint("%/% %:%", month, day, hour, mm);
}

// The game thread, at the end of every VSync (hle_vsync): do what was asked.
state_point :: (t: *Tk) {
    if !states.inited || states.request == .NONE || states.depth != 0  return;
    lock(*states.lock);
    what := states.request;
    slot := states.slot;
    states.request = .NONE;
    unlock(*states.lock);
    if what == .SAVE {
        ok, problem := state_save(t, slot);
        if ok  state_note(tprint("Saved to slot %", slot), state_time_text(state_slot_info(slot).saved_at));
        else   state_note("Couldn't save the state", problem);
        return;
    }
    ok, problem := state_load(t, slot);
    if !ok { state_note(tprint("Slot %", slot), problem); return; }
    state_note(tprint("Loaded slot %", slot), state_time_text(state_slot_info(slot).saved_at));
    // The game goes on from the state's VSync on a new thread; this one's
    // stack belongs to the chain being left. The game thread's context
    // (runtime.ctx, which every service pushes) still links its stack
    // trace into this stack: the new thread starts it afresh, from a node
    // that outlives every thread (each procedure's entry reads the node
    // before it).
    runtime.ctx.stack_trace = *state_root_trace;
    runtime_start(t.r[31]);
    ExitThread_(0);
}

// Restore before the first game thread starts. A failed resume must never
// silently boot a new game or change the player's active slot.
state_resume :: (slot: s32) -> bool, string {
    if slot < 1 || slot > STATE_SLOTS  return false, "Invalid save slot";
    ok, problem := state_load(*runtime.tk, slot);
    if !ok  return false, problem;
    game_settings.state_slot = slot;
    game_settings_save();
    return true, "";
}

#scope_file

state_init :: () {
    if states.inited  return;
    init(*states.lock);
    states.inited = true;
}

state_note :: (title: string, value: string) {
    lock(*states.lock);
    free(states.note_title);
    free(states.note_value);
    states.note_title = copy_string(title);
    states.note_value = copy_string(value);
    states.note_ready = true;
    unlock(*states.lock);
}

state_root_trace: Stack_Trace_Node;

Tk_State :: struct {
    r:       [32] u32;
    hi, lo:  u32;
    overlay: s32;
}

Mdec_Tables :: struct {
    quant_y: [64] u8;
    quant_c: [64] u8;
    scale:   [64] s16;
}

Frame_Size :: struct { w, h: s32; }

Section :: struct { name: string; data: *void; size: s64; }

blank :: (a: *[..] $T) { a.data = null; a.count = 0; a.allocated = 0; }

section :: (found: *Table(string, [] u8), name: string) -> [] u8 {
    _, s := table_find(found, name);
    return s;
}

// A section's name in the file: 16 bytes, NUL-padded.
SECTION_NAME :: 16;

add :: (list: *[..] Section, name: string, data: *void, size: s64) {
    array_add(list, .{name, data, size});
}

state_save :: (t: *Tk, slot: s32) -> bool, string {
    r := *runtime;
    tk: Tk_State;
    tk.r = t.r; tk.hi = t.hi; tk.lo = t.lo; tk.overlay = t.overlay;
    tables: Mdec_Tables;
    tables.quant_y = r.mdec.quant_y; tables.quant_c = r.mdec.quant_c; tables.scale = r.mdec.scale;
    // The structs' own copies, without their pointers (each array's
    // contents is its own section).
    gpu := r.gpu;            gpu.vram = .[]; blank(*gpu.prims);
    snd := spu;              blank(*snd.mix); blank(*snd.cd_input); blank(*snd.wav); snd.wav_path = "";
    cda := cd_audio;         blank(*cda.fifo);
    // The frame, as the window shows it now.
    lock(*r.screen.lock);
    size := Frame_Size.{r.screen.latest.w, r.screen.latest.h};
    pixels := NewArray(size.w * size.h, u32,, temp);
    for y: 0..size.h - 1  memcpy(pixels.data + y * size.w, r.screen.latest.pixels.data + y * FRAME_MAX_W, size.w * 4);
    unlock(*r.screen.lock);

    list: [..] Section;
    list.allocator = temp;
    add(*list, "tk",       *tk, size_of(Tk_State));
    add(*list, "cop0",     r.cop0.data, size_of(type_of(r.cop0)));
    add(*list, "gte",      *r.gte, size_of(Gte));
    add(*list, "ram",      r.ram.data, r.ram.count);
    add(*list, "scratch",  r.scratch.data, r.scratch.count);
    add(*list, "bios",     *r.bios, size_of(Bios));
    add(*list, "libetc",   *r.libetc, size_of(Libetc));
    add(*list, "rcnt",     *r.rcnt, size_of(Root_Counters));
    add(*list, "libcd",    *r.libcd, size_of(Libcd));
    add(*list, "mdec",     *tables, size_of(Mdec_Tables));
    add(*list, "mdec_out", r.mdec.out.data + r.mdec.out_pos, max(0, r.mdec.out.count - r.mdec.out_pos));
    add(*list, "gpu",      *gpu, size_of(Gpu));
    add(*list, "vram",     r.gpu.vram.data, r.gpu.vram.count * 2);
    add(*list, "spu",      *snd, size_of(Spu));
    add(*list, "cd_audio", *cda, size_of(Cd_Audio));
    add(*list, "cd_fifo",  cd_audio.fifo.data + cd_audio.fifo_pos, max(0, cd_audio.fifo.count - cd_audio.fifo_pos) * 2);
    add(*list, "cards",    *r.card_files, size_of(Card_Files));
    add(*list, "frame_size", *size, size_of(Frame_Size));
    add(*list, "frame",    pixels.data, pixels.count * 4);

    h: State_Header;
    memcpy(h.magic.data, STATE_MAGIC.data, 8);
    h.version = STATE_VERSION;
    h.resume_pc = t.r[31];
    h.vblanks = r.libetc.vblanks;
    h.sections = cast(u32) list.count;
    GetSystemTimeAsFileTime_(*h.saved_at);
    h.frame_w = size.w; h.frame_h = size.h;
    memcpy(h.code_hash.data, r.game.code_hash.data, min(r.game.code_hash.count, h.code_hash.count));

    b: String_Builder;
    b.allocator = temp;
    append(*b, cast(*u8) *h, size_of(State_Header));
    for list {
        name: [SECTION_NAME] u8;
        memcpy(name.data, it.name.data, min(it.name.count, SECTION_NAME));
        count := cast(u64) it.size;
        append(*b, name.data, SECTION_NAME);
        append(*b, cast(*u8) *count, 8);
        if it.size  append(*b, cast(*u8) it.data, it.size);
    }
    dir := tprint("%/states", r.memcards.saves_dir);
    if !make_directory_if_it_does_not_exist(dir, recursive = true)  return false, tprint("Can't create %", dir);
    path := state_path(slot);
    temp_path := tprint("%.new", path);
    bytes := builder_string_length(*b);
    if !write_entire_file(temp_path, *b)  return false, tprint("Can't write %", temp_path);
    if !os_move_replace(temp_path, path)  return false, tprint("Can't replace %", path);
    print("[state] saved slot % at frame %, resume at 0x% (% bytes)\n", slot, r.libetc.vblanks, formatInt(t.r[31], base = 16), bytes);
    return true, "";
}

// Check the file once before either displaying its frame or restoring it.
// Section views borrow the caller's file buffer. No runtime state is changed.
state_check :: (data: string, found: *Table(string, [] u8), hash: string) -> bool, string {
    if data.count < size_of(State_Header)  return false, "Damaged";
    h := cast(*State_Header) data.data;
    if memcmp(h.magic.data, STATE_MAGIC.data, 8) != 0 || h.version != STATE_VERSION  return false, "Made by another version";
    if !hash.count  return false, "Choose the game disc first";
    if hash.count > h.code_hash.count || memcmp(h.code_hash.data, hash.data, hash.count) != 0  return false, "Made with another build of the game";

    // The sections, by name.
    found.allocator = temp;
    pos := size_of(State_Header);
    for 1..h.sections {
        if pos + SECTION_NAME + 8 > data.count  return false, "Damaged";
        name: string;
        name.data = data.data + pos;
        name.count = 0;
        while name.count < SECTION_NAME && name.data[name.count]  name.count += 1;
        count := (cast(*u64) (data.data + pos + SECTION_NAME)).*;
        pos += SECTION_NAME + 8;
        if count > cast(u64) (data.count - pos)  return false, "Damaged";
        bytes: [] u8;
        bytes.data = data.data + pos;
        bytes.count = cast(s64) count;
        table_set(found, copy_string(name,, temp), bytes);
        pos += cast(s64) count;
    }
    // Every fixed-size section at its size (else the runtime's layouts changed).
    fixed :: struct { name: string; size: s64; }.[
        .{"tk", size_of(Tk_State)}, .{"cop0", 32 * 4}, .{"gte", size_of(Gte)},
        .{"ram", 2 * 1024 * 1024}, .{"scratch", 1024}, .{"bios", size_of(Bios)},
        .{"libetc", size_of(Libetc)}, .{"rcnt", size_of(Root_Counters)}, .{"libcd", size_of(Libcd)},
        .{"mdec", size_of(Mdec_Tables)}, .{"gpu", size_of(Gpu)}, .{"vram", VRAM_W * VRAM_H * 2},
        .{"spu", size_of(Spu)}, .{"cd_audio", size_of(Cd_Audio)}, .{"cards", size_of(Card_Files)},
        .{"frame_size", size_of(Frame_Size)},
    ];
    for fixed {
        there, s := table_find(found, it.name);
        if !there || s.count != it.size  return false, "Made by another version";
    }
    for name: string.["mdec_out", "cd_fifo", "frame"]  if !table_contains(found, name)  return false, "Made by another version";
    get :: (name: string) -> [] u8 #expand { return section(found, name); }
    size := cast(*Frame_Size) get("frame_size").data;
    if size.w < 0 || size.h < 0 || size.w > FRAME_MAX_W || size.h > FRAME_MAX_H || get("frame").count != size.w * size.h * 4  return false, "Damaged";

    tk := cast(*Tk_State) get("tk").data;
    if !h.resume_pc || h.resume_pc != tk.r[31]  return false, "Damaged";

    return true, "";
}

state_load :: (t: *Tk, slot: s32) -> bool, string {
    r := *runtime;
    data, ok := read_entire_file(state_path(slot), log_errors = false);
    if !ok  return false, "Empty";
    defer free(data);
    found: Table(string, [] u8);
    valid, problem := state_check(data, *found, r.game.code_hash);
    if !valid  return false, problem;
    h := cast(*State_Header) data.data;
    get :: (name: string) -> [] u8 #expand { return section(*found, name); }
    size := cast(*Frame_Size) get("frame_size").data;
    tk := cast(*Tk_State) get("tk").data;

    // Everything checked: the game becomes the state.
    t.r = tk.r; t.hi = tk.hi; t.lo = tk.lo; t.overlay = tk.overlay;
    t.enter_pc = 0; t.resume_pc = 0;
    memcpy(r.cop0.data, get("cop0").data, 32 * 4);
    memcpy(*r.gte, get("gte").data, size_of(Gte));
    memcpy(r.ram.data, get("ram").data, r.ram.count);
    memcpy(r.scratch.data, get("scratch").data, r.scratch.count);
    memcpy(*r.bios, get("bios").data, size_of(Bios));
    memcpy(*r.libetc, get("libetc").data, size_of(Libetc));
    memcpy(*r.rcnt, get("rcnt").data, size_of(Root_Counters));
    memcpy(*r.libcd, get("libcd").data, size_of(Libcd));
    memcpy(*r.card_files, get("cards").data, size_of(Card_Files));
    {
        tables := cast(*Mdec_Tables) get("mdec").data;
        r.mdec.quant_y = tables.quant_y; r.mdec.quant_c = tables.quant_c; r.mdec.scale = tables.scale;
        out := get("mdec_out");
        array_resize(*r.mdec.out, out.count, initialize = false);
        memcpy(r.mdec.out.data, out.data, out.count);
        r.mdec.out_pos = 0;
    }
    {
        vram, prims := r.gpu.vram, r.gpu.prims;
        memcpy(*r.gpu, get("gpu").data, size_of(Gpu));
        r.gpu.vram = vram; r.gpu.prims = prims;
        array_reset_keeping_memory(*r.gpu.prims);
        memcpy(vram.data, get("vram").data, vram.count * 2);
    }
    {
        mix, cd_input, wav, wav_path := spu.mix, spu.cd_input, spu.wav, spu.wav_path;
        memcpy(*spu, get("spu").data, size_of(Spu));
        spu.mix = mix; spu.cd_input = cd_input; spu.wav = wav; spu.wav_path = wav_path;
    }
    {
        fifo := cd_audio.fifo;
        memcpy(*cd_audio, get("cd_audio").data, size_of(Cd_Audio));
        saved := get("cd_fifo");
        array_resize(*fifo, saved.count / 2, initialize = false);
        memcpy(fifo.data, saved.data, saved.count);
        cd_audio.fifo = fifo;
        cd_audio.fifo_pos = 0;
    }
    {
        lock(*r.screen.lock);
        f := *r.screen.latest;
        f.w = size.w; f.h = size.h;
        pixels := cast(*u32) get("frame").data;
        for y: 0..size.h - 1  memcpy(f.pixels.data + y * FRAME_MAX_W, pixels + y * size.w, size.w * 4);
        f.serial += 1;
        unlock(*r.screen.lock);
    }
    r.screen.next_tick = 0;
    audio_out.conv = .{};
    print("[state] loaded slot % (frame %), resume at 0x%\n", slot, r.libetc.vblanks, formatInt(h.resume_pc, base = 16));
    return true, "";
}

#if OS == .WINDOWS {
    SYSTEMTIME_ :: struct { year, month, day_of_week, day, hour, minute, second, milliseconds: u16; }
    kernel32_states :: #system_library "kernel32";
    GetSystemTimeAsFileTime_ :: (ft: *u64) #foreign kernel32_states "GetSystemTimeAsFileTime";
    FileTimeToSystemTime_ :: (ft: *u64, st: *SYSTEMTIME_) -> s32 #foreign kernel32_states "FileTimeToSystemTime";
    SystemTimeToTzSpecificLocalTime_ :: (tz: *void, utc: *SYSTEMTIME_, local: *SYSTEMTIME_) -> s32 #foreign kernel32_states "SystemTimeToTzSpecificLocalTime";
    ExitThread_ :: (code: u32) #foreign kernel32_states "ExitThread";
} else {   // platform/win32_posix.jai
    GetSystemTimeAsFileTime_ :: GetSystemTimeAsFileTime;
    ExitThread_ :: ExitThread;
}
