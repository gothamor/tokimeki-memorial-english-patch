// tkn: the native port's developer tool (docs/native-port.md). The player's
// launcher will drive the same steps.
//
//   tkn build <disc> [--out DIR] [--jobs N] [--clang-dir DIR] [--O1] [--emit-only]
//   tkn run   <disc> [--out DIR] [--frames N] [--screenshot out.png] [--trace-reads] [--log-stray]
//   tkn play  <disc> [--out DIR] [--saves DIR]     the game in a window
//             (also takes --press, --shots, --screenshot, --frames, and
//             --fast-until FRAME: no pacing before that frame, and
//             --crt NAME: the TV the CRT display shows (off, trinitron, tv,
//             pvm, pal, portable, rf, aged, 1084s, author; F4 or the settings page,
//             Esc, in the window), --crt-white tv|9300|7500|6500: its
//             colour temperature (F5), --settings FILE: the player's
//             settings (settings.jai: the launcher's settings.ini; read
//             first, changes in the game written back), --hidden, --mute)
//   tkn import-card <card file> [--slot 1|2] [--saves DIR]
//   --gdb PORT (run/play): a GDB remote stub for tools/emu's scripts, with the
//             debug build (instruction checks) in DIR/debug; --debug builds it.
//   tkn install-tools        download clang and lld (pinned llvm-mingw files)
//
// Memory cards are DIR/card1.mcd and card2.mcd (raw 128 KB images, as
// DuckStation's). `play` keeps them in %APPDATA%\TokimekiNative\saves;
// `run` keeps them in memory unless --saves is given.
//
// <disc> is the original game's .cue (or Track 1 .bin, or its folder).
// DIR defaults to %LOCALAPPDATA%\TokimekiNative\build. The build folder
// holds generated C: game code. Never commit or share it.

#load "common.jai";

usage :: () {
    print("usage:\n  tkn build <disc> [--out DIR] [--jobs N] [--clang-dir DIR] [--O1] [--emit-only]\n  tkn run <disc> [--out DIR] [--saves DIR] [--frames N] [--press ...] [--shots ...] [--screenshot FILE]\n  tkn play <disc> [--out DIR] [--saves DIR] [--crt NAME] [--crt-tweaks TV.KEY=VALUE,...] [--crt-white tv|9300|7500|6500] [--settings FILE] [--hidden] [--mute]\n  tkn import-card <card file> [--slot 1|2] [--saves DIR]\n");
    exit(2);
}

main :: () {
    args := os_command_line_arguments();
    if args.count == 2 && args[1] == "install-tools" {
        print("Build tools: %\n", toolchain_dir());
        tc, ok, error := install_toolchain((message: string) { print("  %\n", message); });
        if !ok { print("%\n", error); exit(1); }
        print("Installed and checked: %\n", tc.clang);
        return;
    }
    if args.count >= 3 && args[1] == "import-card" {
        saves := default_saves_dir();
        slot := 0;
        i := 3;
        while i < args.count {
            if args[i] == "--saves" && i + 1 < args.count { saves = copy_string(path_absolute(args[i + 1])); i += 2; }
            else if args[i] == "--slot" && i + 1 < args.count { slot = string_to_int(args[i + 1]) - 1; i += 2; }
            else usage();
        }
        if slot < 0 || slot > 1  usage();
        ok, result := import_card(args[2], saves, slot);
        if !ok { print("%\n", result); exit(1); }
        data := read_entire_file(result);
        print("Imported % as %:", args[2], result);
        for card_file_names(cast([] u8) data)  print(" %", it);
        print("\n");
        return;
    }
    if args.count < 3  usage();
    command := args[1];
    disc_path := args[2];
    out := default_build_dir();
    jobs := get_number_of_processors();
    clang_dir: string;
    opt := "-O2";
    emit_only := false;
    frames: u32 = 0;
    gdb_port: u16 = 0;
    debug := false;
    i := 3;
    while i < args.count {
        a := args[i];
        if a == "--out" && i + 1 < args.count       { out = copy_string(path_absolute(args[i + 1])); i += 2; }
        else if a == "--jobs" && i + 1 < args.count { jobs = cast(s32) string_to_int(args[i + 1]); i += 2; }
        else if a == "--clang-dir" && i + 1 < args.count { clang_dir = args[i + 1]; i += 2; }
        else if a == "--O1"        { opt = "-O1"; i += 1; }
        else if a == "--emit-only" { emit_only = true; i += 1; }
        else if a == "--frames" && i + 1 < args.count { frames = cast(u32) string_to_int(args[i + 1]); i += 2; }
        else if a == "--gdb" && i + 1 < args.count { gdb_port = cast(u16) string_to_int(args[i + 1]); debug = true; i += 2; }
        else if a == "--debug" { debug = true; i += 1; }
        else if a == "--screenshots" && i + 1 < args.count {
            runtime.screenshot_dir = copy_string(path_absolute(args[i + 1]));
            make_directory_if_it_does_not_exist(runtime.screenshot_dir, recursive = true);
            i += 2;
        }
        else if a == "--crt" && i + 1 < args.count {
            found: bool;
            crt_preset, found = crt_preset_from_name(args[i + 1]);
            if !found { print("--crt: one of %\n", join(..CRT_PRESET_NAMES, ", ")); exit(2); }
            i += 2;
        }
        else if a == "--crt-tweaks" && i + 1 < args.count { crt_apply_tweaks(crt_looks, args[i + 1]); i += 2; }
        else if a == "--settings" && i + 1 < args.count {
            // Before the flags after it, which override it.
            game_settings_path = copy_string(path_absolute(args[i + 1]));
            if !game_settings_load(game_settings_path, *game_settings)  print("No settings in % yet; they'll be written there\n", game_settings_path);
            i += 2;
        }
        else if a == "--crt-white" && i + 1 < args.count {
            found: bool;
            crt_white, found = crt_white_from_name(args[i + 1]);
            if !found { print("--crt-white: one of %\n", join(..CRT_WHITE_NAMES, ", ")); exit(2); }
            i += 2;
        }
        else if a == "--trace-reads" { runtime.trace_reads = true; i += 1; }
        else if a == "--log-stray"   { runtime.log_stray = true; i += 1; }
        else if a == "--log-input" { runtime.screen.log_input = true; i += 1; }
        else if a == "--hidden"    { runtime.screen.hidden = true; i += 1; }    // play: keys still reach it by posted messages
        else if a == "--mute"      { audio_out.muted = true; i += 1; }          // play: the sound runs, the device gets silence
        else if a == "--wav" && i + 1 < args.count { spu.wav_path = copy_string(args[i + 1]); i += 2; }
        else if a == "--fast-until" && i + 1 < args.count { runtime.screen.fast_until = cast(u32) string_to_int(args[i + 1]); i += 2; }
        else if a == "--saves" && i + 1 < args.count { runtime.memcards.saves_dir = copy_string(path_absolute(args[i + 1])); i += 2; }
        else if a == "--screenshot" && i + 1 < args.count { runtime.screenshot_path = copy_string(args[i + 1]); i += 2; }
        else if a == "--press" && i + 1 < args.count {
            ok: bool;
            runtime.presses, ok = parse_presses(args[i + 1]);
            if !ok { print("--press: expected FRAME:BUTTON[+BUTTON],... (up down left right circle cross square triangle start select l1 r1 l2 r2)\n"); exit(2); }
            i += 2;
        }
        else if a == "--dump-ram" && i + 1 < args.count {
            for split(args[i + 1], ",")  array_add(*runtime.dump_ram_frames, cast(u32) string_to_int(it));
            i += 2;
        }
        else if a == "--dump-vram" && i + 1 < args.count { runtime.dump_vram_frame = cast(u32) string_to_int(args[i + 1]); i += 2; }
        else if a == "--dump-prims" && i + 1 < args.count { runtime.dump_prims_frame = cast(u32) string_to_int(args[i + 1]); i += 2; }
        else if a == "--shots" && i + 1 < args.count {
            for split(args[i + 1], ",")  array_add(*runtime.shots, cast(u32) string_to_int(it));
            i += 2;
        }
        else usage();
    }

    bundle, bundle_ok, bundle_error := load_bundle();
    if !bundle_ok { print("The English patch data is unusable: %\n", bundle_error); exit(1); }
    check := check_disc(disc_path, *bundle);
    vd, vd_ok, vd_error := vdisc_open(*check, *bundle);
    if !vd_ok { print("%\n", vd_error); exit(1); }
    print("Disc: % (%)\n", check.disc.track1_path, ifx vd.patch then "original, English applied in memory" else "already English");

    build :: (vd: *Virtual_Disc, out: string, jobs: s32, opt: string, clang_dir: string, emit_only: bool, debug: bool) -> bool {
        tc: Toolchain;
        if !emit_only {
            found: bool;
            tc, found = find_toolchain(clang_dir);
            if !found {
                print("No build tools found; downloading them.\n");
                error: string;
                tc, found, error = install_toolchain((message: string) { print("  %\n", message); });
                if !found { print("%\n", error); return false; }
            }
            print("Toolchain: %\n", tc.clang);
        }
        r := recompile(vd, .{build_dir = out, toolchain = tc, jobs = jobs, opt = opt, emit_only = emit_only, hooks_text = HOOKS_TXT, debug = debug});
        s := r.stats;
        print("Modules %, functions %, instructions %, C files %\n", r.modules, s.functions, s.instructions, r.c_files);
        print("Load delays emitted exactly %, into a branch %; branches in delay slots %; computed jumps %; BIOS stubs %\n",
              s.load_delay_fixed, s.load_delay_cti, s.cti_in_delay_slot, s.indirect_jumps, s.bios_stubs);
        print("Functions replaced by native code: %\n", s.hooked);
        print("Analysis %s, C %s", formatFloat(r.seconds_analysis, trailing_width = 2), formatFloat(r.seconds_emit, trailing_width = 2));
        if !emit_only  print(", compile %s (% files), link %s", formatFloat(r.seconds_compile, trailing_width = 1), r.compiled,
                             formatFloat(r.seconds_link, trailing_width = 2));
        print("\n");
        if !r.ok { print("Build failed:\n%\n", r.error); return false; }
        print("Built % in %\n", ifx emit_only then "C sources" else GAME_LIBRARY, out);
        return true;
    }

    if command == "build" {
        if !build(*vd, ifx debug then copy_string(tprint("%/debug", out)) else out, jobs, opt, clang_dir, emit_only, debug)  exit(1);
        return;
    }

    if command == "run" || command == "play" {
        // A debugger needs the debug build (instruction checks), kept in its own folder.
        if debug  out = copy_string(tprint("%/debug", out));   // heap: the build resets temporary storage
        dll := copy_string(tprint("%/%", out, GAME_LIBRARY));
        expected, hash_problem := expected_code_hash(*vd, HOOKS_TXT, debug);
        if hash_problem { print("%\n", hash_problem); exit(1); }
        // A game.dll that is missing, from another runtime version, or made
        // from other code (a newer translation, other hooks) is rebuilt
        // first: incremental, seconds when little changed.
        game, ok, error := load_game_dll(dll);
        if !ok || game.code_hash != expected {
            if ok  library_close(game.handle);
            print("% %; building it.\n", dll, ifx !ok then error else "is out of date (the English patch or the hooks changed)");
            if !build(*vd, out, jobs, opt, clang_dir, false, debug)  exit(1);
            game, ok, error = load_game_dll(dll);
            if !ok { print("%\n", error); exit(1); }
            if game.code_hash != expected { print("% still doesn't match this disc and patch\n", dll); exit(1); }
        }
        print("%: % modules, % hooks\n", GAME_LIBRARY, game.module_count, game.hook_names.count);
        runtime.max_frames = frames;
        if command == "play" && !runtime.memcards.saves_dir  runtime.memcards.saves_dir = default_saves_dir();
        if runtime.memcards.saves_dir  print("Memory cards: %\n", runtime.memcards.saves_dir);
        init_ok, init_error := runtime_init(*vd, *game);
        if !init_ok { print("%\n", init_error); exit(1); }
        if gdb_port  debugger_start(gdb_port);
        if command == "play"  runtime_play();
        else runtime_run();
        return;
    }
    usage();
}
