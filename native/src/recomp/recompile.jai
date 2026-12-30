// The build on the player's PC: read the code from the virtual disc,
// discover the functions, write C into the build folder, compile it with
// clang and link game.dll. Incremental: a C file whose text didn't change
// keeps its object.

NEVER_LOADED :: string.["CDROM/EXEDIR/EVENT.EXN", "CDROM/EXEDIR/GYOZI.EXN"];   // game-internals §3

TK_RUNTIME_H :: #run,host -> string {   // on the compiling machine, so a cross-compile works
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../c/tk_runtime.h", #filepath));
    assert(ok, "native/c/tk_runtime.h is missing");
    return data;
};

HOOKS_TXT :: #run,host -> string {
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../data/hooks.txt", #filepath));
    assert(ok, "native/data/hooks.txt is missing");
    return data;
};

// Read hooks.txt into p.hooks; every address must be a function start.
load_hooks :: (p: *Program, text: string) -> error: string {
    line_number := 0;
    for raw_line: split(text, "\n",, temp) {
        line := trim_right(raw_line, "\r");
        line_number += 1;
        hash := find_index_from_left(line, #char "#");
        if hash >= 0  line = slice(line, 0, hash);
        line = trim(line);
        if !line.count  continue;
        parts := split(line, " ",, temp);
        words: [..] string;
        words.allocator = temp;
        for parts  if it.count  array_add(*words, it);
        if words.count != 2  return tprint("hooks.txt line %: expected ADDRESS NAME", line_number);
        target := words[0];
        m := p.modules[0];
        colon := find_index_from_left(target, #char ":");
        if colon >= 0 {
            name := slice(target, 0, colon);
            m = null;
            for p.modules  if it.name == name  m = it;
            if !m  return tprint("hooks.txt line %: no module %", line_number, name);
            target = slice(target, colon + 1, target.count - colon - 1);
        }
        if begins_with(target, "0x") || begins_with(target, "0X")  target = slice(target, 2, target.count - 2);
        value, ok := string_to_int(target, 16, u32);
        if !ok  return tprint("hooks.txt line %: bad address", line_number);
        if !find_function(p, m, value)  return tprint("hooks.txt line %: % isn't the start of a function in %", line_number, hex32(value), m.name);
        array_add(*p.hooks, .{m, value, copy_string(words[1])});
    }
    return "";
}

Toolchain :: struct {
    clang:    string;
    lld_link: string;        // Windows; on macOS and Linux clang links (the system's ld)
    lld_flavor_link: bool;   // lld_link is ld.lld (llvm-mingw): run it as `-flavor link`
    sdk:      string;        // macOS: the SDK (xcrun --show-sdk-path), for -isysroot
}

// The game's library, in the build folder.
#if OS == .WINDOWS     GAME_LIBRARY :: "game.dll";
else #if OS == .MACOS  GAME_LIBRARY :: "game.dylib";
else                   GAME_LIBRARY :: "game.so";

// macOS: what the game library is built for, this program's own CPU (the
// Apple Silicon launcher builds an arm64 game, the Intel one an x86-64 one).
#if CPU == .ARM64  MACOS_TARGET :: "arm64-apple-macos13";
else               MACOS_TARGET :: "x86_64-apple-macos13";

// Linux: the system's clang builds for the system itself (no --target: it
// then finds the distro's own libc to link against). The name only goes
// into the code hash.
#if CPU == .ARM64  LINUX_TARGET :: "aarch64-linux-gnu";
else               LINUX_TARGET :: "x86_64-linux-gnu";

#if OS == .MACOS       GAME_TARGET :: MACOS_TARGET;
else #if OS == .LINUX  GAME_TARGET :: LINUX_TARGET;

Recompile_Options :: struct {
    build_dir:  string;
    toolchain:  Toolchain;
    jobs:       s32;
    opt:        string = "-O2";
    emit_only:  bool;
    hooks_text: string;    // native/data/hooks.txt (HOOKS_TXT for the game)
    debug:      bool;      // debugger checks (tkn --gdb); a build of its own
    progress:   *Build_Progress;   // optional: read by another thread (the launcher's UI)
}

// What a build is doing, for a UI on another thread. The build writes
// stage, done and total; the UI may set cancel, and the build then stops
// at its next step (a running clang is stopped at once).
Build_Stage :: enum s32 { STARTING; TOOLS; READING; ANALYSING; WRITING; COMPILING; LINKING; DONE; }

Build_Progress :: struct {
    stage:       Build_Stage;
    done, total: s32;               // COMPILING: C files
    bytes_done, bytes_total: s64;   // TOOLS: the download
    cancel:      s32;
}

Recompile_Result :: struct {
    ok:         bool;
    error:      string;
    stats:      Emit_Stats;
    modules:    s64;
    c_files:    s64;
    compiled:   s64;      // objects rebuilt this time
    cancelled:  bool;
    dll_path:   string;
    seconds_analysis, seconds_emit, seconds_compile, seconds_link: float64;
}

load_modules :: (vd: *Virtual_Disc, p: *Program) -> string {
    entries, problem := iso_list(vd);
    if problem  return problem;

    exe := iso_find(entries, "SLPM_86.053");
    if !exe  return "SLPM_86.053 isn't on the disc";
    data, read_problem := vdisc_read_file(vd, exe.lba, exe.size);
    if read_problem  return read_problem;
    if data.count < 0x800 || memcmp(data.data, "PS-X EXE".data, 8) != 0  return "SLPM_86.053 isn't a PS-X EXE";
    t_addr := (cast(*u32) (data.data + 0x18)).*;
    t_size := (cast(*u32) (data.data + 0x1C)).*;
    if t_addr != EXE_BASE || 0x800 + cast(s64) t_size > data.count  return "SLPM_86.053 has an unexpected layout";
    m := New(Code_Module);
    m.name = "SLPM_86.053";
    m.prefix = "f";
    m.index = 0;
    m.base = t_addr;
    m.words.data = cast(*u32) (data.data + 0x800);
    m.words.count = t_size / 4;
    m.lba = exe.lba;
    m.sectors = (exe.size + DATA_SIZE - 1) / DATA_SIZE;
    array_add(*p.modules, m);

    overlays: [..] *Iso_Entry;
    overlays.allocator = temp;
    for * entries {
        if !begins_with(it.path, "CDROM/EXEDIR/") || !ends_with(it.path, ".EXN")  continue;
        if array_find(NEVER_LOADED, it.path)  continue;
        array_add(*overlays, it);
    }
    quick_sort(overlays, (a: *Iso_Entry, b: *Iso_Entry) -> s64 { return compare(a.path, b.path); });
    for e: overlays {
        bytes, problem := vdisc_read_file(vd, e.lba, min(e.size, OVERLAY_SIZE));
        if problem  return problem;
        o := New(Code_Module);
        o.name = copy_string(path_name(e.path));
        stem := slice(o.name, 0, find_index_from_left(o.name, #char "."));
        prefix := copy_string(stem);
        for 0..prefix.count - 1 {
            c := prefix[it];
            if !((c >= #char "A" && c <= #char "Z") || (c >= #char "0" && c <= #char "9"))  prefix[it] = #char "_";
        }
        o.prefix = prefix;
        o.index = cast(s32) p.modules.count;
        o.base = OVERLAY_BASE;
        o.words.data = cast(*u32) bytes.data;
        o.words.count = bytes.count / 4;
        o.lba = e.lba;
        o.sectors = (e.size + DATA_SIZE - 1) / DATA_SIZE;
        array_add(*p.modules, o);
    }
    return "";
}

#scope_file

write_if_changed :: (path: string, text: string) -> changed: bool, ok: bool {
    old, exists := read_entire_file(path, log_errors = false);
    if exists && old == text { free(old); return false, true; }
    if exists  free(old);
    return true, write_entire_file(path, text);
}

file_mtime :: (path: string) -> s64 {
    modtime, size, ok := file_modtime_and_size(path);
    return ifx ok then to_milliseconds(modtime) else 0;
}

Compile_Job :: struct {
    commands:  [] [] string;
    progress:  *Build_Progress;
    cancel:    *s32;
    next:      s32;    // atomically claimed
    failed:    s32;
    errors:    [..] string;
    lock:      Mutex;
}

compile_worker :: (thread: *Thread) -> s64 {
    job := cast(*Compile_Job) thread.data;
    while true {
        k := atomic_add(*job.next, 1);   // returns the value before the add
        if k >= job.commands.count || job.failed  break;
        ok, out, cancelled := run_tool(job.commands[k], job.cancel);
        if !ok {
            lock(*job.lock);
            job.failed = 1;
            if !cancelled  array_add(*job.errors, copy_string(tprint("% failed:\n%", job.commands[k][job.commands[k].count - 1], out)));
            unlock(*job.lock);
        } else if job.progress  atomic_add(*job.progress.done, 1);
        reset_temporary_storage();
    }
    return 0;
}

#scope_export

// What the generated code was made from: every module's name, base and
// bytes (the EXE and overlays with the English patch applied) and the hook
// list, and the generator's version. game.dll carries it (tk_code_hash); the runtime refuses a game.dll
// whose hash isn't the one of the disc and bundle it runs with, since the
// code would then disagree with the data (for example the English font's
// address in the extension segment, which moves when the string bank
// changes).
program_code_hash :: (p: *Program, hooks_text: string) -> string {
    s: Sha256;
    sha256_init(*s);
    if p.debug  sha256_update(*s, "debug".data, 5);
    version: u32 = RECOMP_VERSION;   // a generator change rebuilds game.dll too
    sha256_update(*s, cast(*u8) *version, 4);
    for m: p.modules {
        sha256_update(*s, m.name.data, m.name.count);
        base := m.base;
        sha256_update(*s, cast(*u8) *base, 4);
        sha256_update(*s, cast(*u8) m.words.data, m.words.count * 4);
    }
    sha256_update(*s, hooks_text.data, hooks_text.count);
    #if OS != .WINDOWS  sha256_update(*s, GAME_TARGET.data, GAME_TARGET.count);   // another CPU: another build
    digest := sha256_final(*s);
    hex :: "0123456789abcdef";
    out := alloc_string(64);
    for i: 0..31 {
        out[2 * i]     = hex[digest[i] >> 4];
        out[2 * i + 1] = hex[digest[i] & 15];
    }
    return out;
}

// The hash a game.dll for this disc and bundle must carry.
expected_code_hash :: (vd: *Virtual_Disc, hooks_text: string, debug := false) -> string, problem: string {
    p := New(Program);
    p.debug = debug;
    problem := load_modules(vd, p);
    if problem  return "", problem;
    return program_code_hash(p, hooks_text), "";
}

recompile :: (vd: *Virtual_Disc, opts: Recompile_Options) -> Recompile_Result {
    if opts.progress  opts.progress.stage = .READING;
    p := New(Program);
    problem := load_modules(vd, p);
    if problem  return .{error = problem};
    return recompile_program(p, opts);
}

// Discover, emit, compile and link an already loaded program (the game, or
// a test's hand-assembled modules).
recompile_program :: (p: *Program, opts: Recompile_Options) -> Recompile_Result {
    p.debug = opts.debug;
    r: Recompile_Result;
    fail :: (message: string) #expand { r.error = message; return,invoker r; }
    progress := opts.progress;
    cancel: *s32 = ifx progress then *progress.cancel else null;
    stage :: (s: Build_Stage) #expand {
        if progress  progress.stage = s;
        if cancel && cancel.* { r.cancelled = true; r.error = "Cancelled"; return,invoker r; }
    }
    stage(.ANALYSING);

    t0 := current_time_monotonic();
    discover(p);
    if opts.hooks_text.count {
        problem := load_hooks(p, opts.hooks_text);
        if problem  fail(problem);
    }
    r.modules = p.modules.count;
    t1 := current_time_monotonic();
    r.seconds_analysis = to_float64_seconds(t1 - t0);

    if !make_directory_if_it_does_not_exist(opts.build_dir, recursive = true)  fail(tprint("Couldn't create %", opts.build_dir));
    c_dir := copy_string(tprint("%/c", opts.build_dir));
    make_directory_if_it_does_not_exist(c_dir);

    // Functions in a stable order: module, then address.
    funcs := array_copy(p.functions);
    quick_sort(funcs, (a: *Function, b: *Function) -> s64 {
        if a.module.index != b.module.index  return a.module.index - b.module.index;
        return cast(s64) a.start - cast(s64) b.start;
    });

    stage(.WRITING);
    write_if_changed(tprint("%/tk_runtime.h", c_dir), TK_RUNTIME_H);

    // Declarations.
    {
        b: String_Builder;
        print_to_builder(*b, "/* Generated by the Tokimeki native port's recompiler %. Game code: never commit or share. */\n", RECOMP_VERSION);
        if p.debug  print_to_builder(*b, "#define TK_DEBUG 1\n");
        print_to_builder(*b, "#include \"tk_runtime.h\"\n");
        for funcs  print_to_builder(*b, "void %(Tk *t);\n", func_name(it));
        write_if_changed(tprint("%/decls.h", c_dir), builder_to_string(*b));
    }

    // Function bodies, in chunks of about the same instruction count.
    CHUNK_INSTRUCTIONS :: 20000;
    c_files: [..] string;
    {
        k := 0;
        chunk := 0;
        while k < funcs.count {
            b: String_Builder;
            print_to_builder(*b, "#include \"decls.h\"\n\n");
            n := 0;
            while k < funcs.count && (n < CHUNK_INSTRUCTIONS || n == 0) {
                emit_function(p, funcs[k], *b, *r.stats);
                n += funcs[k].insns.count;
                k += 1;
            }
            path := copy_string(tprint("%/game_%.c", c_dir, formatInt(chunk, minimum_digits = 3)));
            _, ok := write_if_changed(path, builder_to_string(*b));
            if !ok  fail(tprint("Couldn't write %", path));
            array_add(*c_files, path);
            chunk += 1;
            reset_temporary_storage();
        }
    }

    // Indirect calls and the exported entry points.
    {
        b: String_Builder;
        print_to_builder(*b, "#include \"decls.h\"\n\n");
        for m: p.modules {
            print_to_builder(*b, "static int dispatch_%(Tk *t, u32 a) {\n    switch (a) {\n", m.prefix);
            for f: funcs {
                if f.module != m  continue;
                print_to_builder(*b, "    case 0x%u: %(t); return 1;\n", formatInt(f.start, base = 16), func_name(f));
            }
            print_to_builder(*b, "    }\n    return 0;\n}\n\n");
        }
        // A save state's resume: the function holding a return site, entered there.
        for m: p.modules {
            print_to_builder(*b, "static int resume_%(Tk *t, u32 a) {\n    switch (a) {\n", m.prefix);
            done: Table(u32, bool);
            done.allocator = temp;
            for f: funcs {
                if f.module != m  continue;
                for site: return_sites(p, f) {
                    if table_contains(*done, site)  continue;   // shared code: the first function holding it
                    table_set(*done, site, true);
                    print_to_builder(*b, "    case 0x%u: t->enter_pc = a; %(t); return 1;\n", formatInt(site, base = 16), func_name(f));
                }
            }
            print_to_builder(*b, "    }\n    return 0;\n}\n\n");
        }
        print_to_builder(*b, "#define TK_MODULES %\n", p.modules.count);
        print_to_builder(*b, "static int (*const dispatch[TK_MODULES])(Tk *, u32) = {");
        for p.modules  print_to_builder(*b, " dispatch_%,", it.prefix);
        print_to_builder(*b, " };\n");
        print_to_builder(*b, "static int (*const resume[TK_MODULES])(Tk *, u32) = {");
        for p.modules  print_to_builder(*b, " resume_%,", it.prefix);
        print_to_builder(*b, " };\n");
        print_to_builder(*b, "static const char *const module_names[TK_MODULES] = {");
        for p.modules  print_to_builder(*b, " \"%\",", it.name);
        print_to_builder(*b, " };\n");
        print_to_builder(*b, "#define TK_HOOKS %\n", p.hooks.count);
        print_to_builder(*b, "static const char *const hook_names[TK_HOOKS + 1] = {");
        for p.hooks  print_to_builder(*b, " \"%\",", it.name);
        print_to_builder(*b, " 0 };\n");
        print_to_builder(*b, "static const u32 module_lbas[TK_MODULES] = {");
        for p.modules  print_to_builder(*b, " %,", it.lba);
        print_to_builder(*b, " };\n\n");
        print_to_builder(*b, #string C
void tk_icall(Tk *t, u32 a, u32 pc) {
    u32 k = (a & 0x1FFFFFFFu) | 0x80000000u;
    if (k >= 0x80132000u && k < 0x80162000u) {
        if (t->overlay > 0 && t->overlay < TK_MODULES && dispatch[t->overlay](t, k)) return;
    } else if (dispatch[0](t, k)) return;
    t->api->bad_call(t, a, pc);
}

/* Debug builds: a debugger moved pc out of the stopped function. If the new
 * pc is a function's entry, call it (with ra as the debugger left it) and
 * return 1; else 0. */
int tk_dcall(Tk *t, u32 a) {
    u32 k = (a & 0x1FFFFFFFu) | 0x80000000u;
    if (k >= 0x80132000u && k < 0x80162000u)
        return t->overlay > 0 && t->overlay < TK_MODULES && dispatch[t->overlay](t, k);
    return dispatch[0](t, k);
}

/* A save state's resume (native/src/runtime/states.jai): the guest's call
 * chain is in its registers and RAM, the return addresses on its own stack.
 * Enter the function holding pc there; when it returns (jr ra), go on in
 * its caller at r31, and so on up. The outermost function never returns. */
static int tk_resume_one(Tk *t, u32 a) {
    u32 k = (a & 0x1FFFFFFFu) | 0x80000000u;
    if (k >= 0x80132000u && k < 0x80162000u)
        return t->overlay > 0 && t->overlay < TK_MODULES && resume[t->overlay](t, k);
    return resume[0](t, k);
}

TK_EXPORT void tk_continue(Tk *t, u32 pc) {
    for (;;) {
        if (!tk_resume_one(t, pc)) { t->api->bad_jump(t, pc, 0); return; }
        pc = t->r[31];
    }
}

TK_EXPORT u32 tk_abi_version(void) { return TK_ABI_VERSION; }
TK_EXPORT u32 tk_sizeof_tk(void) { return (u32)sizeof(Tk); }
TK_EXPORT u32 tk_sizeof_api(void) { return (u32)sizeof(Tk_Api); }
TK_EXPORT u32 tk_module_count(void) { return TK_MODULES; }
TK_EXPORT const char *tk_module_name(u32 i) { return i < TK_MODULES ? module_names[i] : 0; }
TK_EXPORT u32 tk_module_lba(u32 i) { return i < TK_MODULES ? module_lbas[i] : 0; }
TK_EXPORT void tk_call(Tk *t, u32 a) { tk_icall(t, a, 0); }
TK_EXPORT u32 tk_hook_count(void) { return TK_HOOKS; }
TK_EXPORT const char *tk_hook_name(u32 i) { return i < TK_HOOKS ? hook_names[i] : 0; }
C);
        entry := find_function(p, p.modules[0], p.entry);
        if !entry  fail("The entry point isn't a function");
        print_to_builder(*b, "TK_EXPORT void tk_run(Tk *t) { %(t); }\n", func_name(entry));
        print_to_builder(*b, "TK_EXPORT const char *tk_code_hash(void) { return \"%\"; }\n", program_code_hash(p, opts.hooks_text));
        path := copy_string(tprint("%/dispatch.c", c_dir));
        write_if_changed(path, builder_to_string(*b));
        array_add(*c_files, path);
    }
    r.c_files = c_files.count;
    t2 := current_time_monotonic();
    r.seconds_emit = to_float64_seconds(t2 - t1);
    if opts.emit_only { r.ok = true; return r; }

    // Compile what changed (an object older than its C file or the headers).
    obj_dir := tprint("%/obj", opts.build_dir);
    make_directory_if_it_does_not_exist(obj_dir);
    headers := max(file_mtime(tprint("%/decls.h", c_dir)), file_mtime(tprint("%/tk_runtime.h", c_dir)));
    commands: [..] [] string;
    objects: [..] string;
    for c: c_files {
        obj := tprint("%/%.%", obj_dir, path_strip_extension(path_filename(c)), OBJECT_EXTENSION);
        array_add(*objects, obj);
        om := file_mtime(obj);
        if om && om >= file_mtime(c) && om >= headers  continue;
        #if OS == .WINDOWS {
            array_add(*commands, array_copy(string.[
                opts.toolchain.clang, "--target=x86_64-pc-windows-msvc", opts.opt,
                "-ffreestanding", "-fno-builtin", "-nostdlib", "-fno-stack-protector", "-mno-stack-arg-probe",
                "-w", "-g", "-gcodeview", "-c", "-o", obj, c,
            ]));
        } else #if OS == .LINUX {
            // As on macOS (-fno-strict-aliasing above all), plus position-
            // independent code for a shared library, and none of the
            // hardening distros turn on by default (stack clash probes,
            // CET's endbr64): the game's code is all ours, and they'd cost
            // time in every one of its many small functions.
            array_add(*commands, array_copy(string.[
                opts.toolchain.clang, opts.opt, "-fPIC",
                "-ffreestanding", "-fno-builtin", "-fno-stack-protector", "-fno-strict-aliasing",
                "-fno-stack-clash-protection", "-fcf-protection=none", "-U_FORTIFY_SOURCE",
                "-fvisibility=hidden", "-w", "-g", "-c", "-o", obj, c,
            ]));
        } else {
            // -fno-strict-aliasing: clang assumes strict aliasing for
            // Darwin (it doesn't for the MSVC target), and the game's RAM
            // is read at mixed widths; without it accesses are reordered.
            command: [..] string;
            array_add(*command, opts.toolchain.clang, tprint("--target=%", MACOS_TARGET), opts.opt,
                      "-ffreestanding", "-fno-builtin", "-fno-stack-protector", "-fno-strict-aliasing",
                      "-fvisibility=hidden", "-w", "-g");
            if opts.toolchain.sdk.count  array_add(*command, "-isysroot", opts.toolchain.sdk);
            array_add(*command, "-c", "-o", obj, c);
            array_add(*commands, command);
        }
    }
    r.compiled = commands.count;
    if progress { progress.done = 0; progress.total = cast(s32) commands.count; }
    stage(.COMPILING);
    if commands.count {
        job: Compile_Job;
        job.commands = commands;
        job.progress = progress;
        job.cancel = cancel;
        init(*job.lock);
        n := clamp(opts.jobs, 1, 64);
        threads := NewArray(n, Thread,, temp);
        for * threads { thread_init(it, compile_worker); it.data = *job; thread_start(it); }
        for * threads { while !thread_is_done(it)  sleep_milliseconds(20); thread_deinit(it); }
        if cancel && cancel.* { r.cancelled = true; fail("Cancelled"); }
        if job.failed {
            b: String_Builder;
            for job.errors  append(*b, it);
            fail(builder_to_string(*b));
        }
    }
    t3 := current_time_monotonic();
    r.seconds_compile = to_float64_seconds(t3 - t2);

    stage(.LINKING);
    r.dll_path = tprint("%/%", opts.build_dir, GAME_LIBRARY);
    link: [..] string;
    #if OS == .WINDOWS {
        array_add(*link, opts.toolchain.lld_link);
        if opts.toolchain.lld_flavor_link  array_add(*link, "-flavor", "link");
        array_add(*link, "-dll", "-noentry", "-nodefaultlib", "-debug", "-machine:x64",
                  tprint("-out:%", r.dll_path), tprint("-pdb:%/game.pdb", opts.build_dir));
        array_add(*link, ..objects);
    } else #if OS == .LINUX {
        // Linked to a new name, then renamed over the old one, as on macOS:
        // a running game has the old file mapped. libc only for what clang
        // itself may call (memcpy, memset); -z defs makes anything else
        // missing fail here, not when the game loads.
        linked := tprint("%.new", r.dll_path);
        array_add(*link, opts.toolchain.clang, "-shared", "-nostdlib", tprint("-Wl,-soname,%", GAME_LIBRARY),
                  "-Wl,-z,defs", "-Wl,-z,noexecstack", "-o", linked);
        array_add(*link, ..objects);
        array_add(*link, "-lc");
    } else {
        // Linked to a new name, then renamed over the old one: macOS may
        // kill a process whose loaded, signed library is rewritten in place.
        // (ld signs arm64 output ad hoc by itself.) libSystem only for what
        // clang itself may call (memcpy for a large copy, stack probes).
        linked := tprint("%.new", r.dll_path);
        array_add(*link, opts.toolchain.clang, tprint("--target=%", MACOS_TARGET), "-dynamiclib", "-nostdlib", "-lSystem",
                  tprint("-Wl,-install_name,@rpath/%", GAME_LIBRARY), "-o", linked);
        if opts.toolchain.sdk.count  array_add(*link, "-isysroot", opts.toolchain.sdk);
        array_add(*link, ..objects);
    }
    ok, out, cancelled := run_tool(link, cancel);
    if cancelled { r.cancelled = true; fail("Cancelled"); }
    if !ok  fail(tprint("Linking failed:\n%", out));
    #if OS != .WINDOWS {
        if !os_move_replace(tprint("%.new", r.dll_path), r.dll_path)  fail(tprint("Couldn't replace %", r.dll_path));
        // The code hash beside the library, so the launcher can tell whether
        // it's current without loading it (game_build_state).
        if !write_entire_file(tprint("%/%", opts.build_dir, GAME_HASH_FILE), program_code_hash(p, opts.hooks_text))
            fail(tprint("Couldn't write %/%", opts.build_dir, GAME_HASH_FILE));
    }
    r.seconds_link = to_float64_seconds(current_time_monotonic() - t3);
    if progress  progress.stage = .DONE;
    r.ok = true;
    return r;
}

#if OS == .WINDOWS  OBJECT_EXTENSION :: "obj";
else                OBJECT_EXTENSION :: "o";

// macOS and Linux: the game library's code hash, written after a successful link.
GAME_HASH_FILE :: "game.hash";

#if OS == .LINUX {

// Linux: the system's clang. The generated C needs musttail (a guest jump
// to another function is a tail call; without it the stack grows with
// every one): clang has it, GCC only from 15. So: an explicit folder or
// $TOKI_CC first (whatever it is, if it passes the test), then clang and
// the versioned clang-NN on PATH, newest first, then gcc and cc, each kept
// only if it compiles a musttail call.
find_toolchain :: (explicit_dir := "") -> Toolchain, ok: bool {
    tc: Toolchain;
    candidates: [..] string;
    candidates.allocator = temp;
    if explicit_dir.count {
        array_add(*candidates, path_combine(explicit_dir, "clang"));
    } else {
        cc := env("TOKI_CC");
        if cc.count  array_add(*candidates, cc);
        dirs := split(env("PATH"), ":",, temp);
        find :: (name: string, dirs: [] string) -> string {
            for dirs {
                if !it.count  continue;
                path := path_combine(it, name);
                if os_path_kind(path) == .FILE  return path;
            }
            return "";
        }
        c := find("clang", dirs);
        if c.count  array_add(*candidates, c);
        for < version: 12..40 {
            c := find(tprint("clang-%", version), dirs);
            if c.count  array_add(*candidates, c);
        }
        for string.["gcc", "cc"] {
            c := find(it, dirs);
            if c.count  array_add(*candidates, c);
        }
    }
    for candidates {
        if !compiles_musttail(it)  continue;
        tc.clang = copy_string(it);
        return tc, true;
    }
    return tc, false;
}

#scope_file
compiles_musttail :: (cc: string) -> bool {
    if os_path_kind(cc) != .FILE  return false;
    dir := app_folder(.LOCAL);
    if !dir.count  dir = "/tmp";
    dir = tprint("%/TokimekiPatcher", dir);
    make_directory_if_it_does_not_exist(dir, recursive = true);
    source := tprint("%/musttail_test.c", dir);
    TEST :: "int g(int);\nint f(int x) { __attribute__((musttail)) return g(x); }\n";
    if !write_entire_file(source, TEST)  return false;
    object := tprint("%/musttail_test.o", dir);
    ok := run_tool(string.[cc, "-c", "-O1", "-fPIC", "-o", object, source]);
    os_delete_file(source);
    os_delete_file(object);
    return ok;
}
#scope_export

} else #if OS == .MACOS {

// macOS: Xcode's clang (the Command Line Tools or Xcode). `xcode-select -p`
// first: with no developer tools, `xcrun` and /usr/bin/clang open the
// system's "install the tools?" dialog, which only a click should do
// (install_toolchain).
find_toolchain :: (explicit_dir := "") -> Toolchain, ok: bool {
    tc: Toolchain;
    if explicit_dir.count {
        clang := path_combine(explicit_dir, "clang");
        if os_path_kind(clang) != .FILE  return tc, false;
        tc.clang = copy_string(clang);
        return tc, true;
    }
    selected, path := run_tool(string.["/usr/bin/xcode-select", "-p"]);
    if !selected || !trim(path).count  return tc, false;
    found, clang := run_tool(string.["/usr/bin/xcrun", "--find", "clang"]);
    clang = trim(clang);
    if !found || os_path_kind(clang) != .FILE  return tc, false;
    tc.clang = copy_string(clang);
    has_sdk, sdk := run_tool(string.["/usr/bin/xcrun", "--sdk", "macosx", "--show-sdk-path"]);
    sdk = trim(sdk);
    if has_sdk && os_path_kind(sdk) == .DIRECTORY  tc.sdk = copy_string(sdk);
    return tc, true;
}

} else {

// clang and lld-link: an explicit folder, then the installed build tools,
// then PATH.
find_toolchain :: (explicit_dir := "") -> Toolchain, ok: bool {
    tc: Toolchain;
    try_dir :: (dir: string, tc: *Toolchain) -> bool {
        clang := path_combine(dir, "clang.exe");
        lld := path_combine(dir, "lld-link.exe");
        if os_path_kind(clang) == .FILE && os_path_kind(lld) == .FILE { tc.clang = copy_string(clang); tc.lld_link = copy_string(lld); return true; }
        return false;
    }
    if explicit_dir.count  return tc, try_dir(explicit_dir, *tc);
    installed, ok := installed_toolchain();
    if ok  return installed, true;
    path_var := env("PATH");
    for split(path_var, ";") {
        if it.count && try_dir(trim(it, "\""), *tc)  return tc, true;
    }
    return tc, false;
}

}
