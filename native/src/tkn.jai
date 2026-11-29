// tkn: the native port's developer tool (docs/native-port.md). The player's
// launcher will drive the same steps.
//
//   tkn build <disc> [--out DIR] [--jobs N] [--clang-dir DIR] [--O1] [--emit-only]
//   tkn run   <disc> [--out DIR] [--frames N] [--screenshot out.png] [--trace-reads] [--log-stray]
//   tkn play  <disc> [--out DIR]     the game in a window
//   tkn install-tools        download clang and lld (pinned llvm-mingw files)
//
// <disc> is the original game's .cue (or Track 1 .bin, or its folder).
// DIR defaults to %LOCALAPPDATA%\TokimekiNative\build. The build folder
// holds generated C: game code. Never commit or share it.

#load "common.jai";

usage :: () {
    print("usage:\n  tkn build <disc> [--out DIR] [--jobs N] [--clang-dir DIR] [--O1] [--emit-only]\n  tkn run <disc> [--out DIR]\n");
    exit(2);
}

default_build_dir :: () -> string {
    local := env("LOCALAPPDATA");
    if !local.count  local = ".";
    return copy_string(tprint("%\\TokimekiNative\\build", local));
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
    if args.count < 3  usage();
    command := args[1];
    disc_path := args[2];
    out := default_build_dir();
    jobs := get_number_of_processors();
    clang_dir: string;
    opt := "-O2";
    emit_only := false;
    frames: u32 = 0;
    i := 3;
    while i < args.count {
        a := args[i];
        if a == "--out" && i + 1 < args.count       { out = copy_string(path_absolute(args[i + 1])); i += 2; }
        else if a == "--jobs" && i + 1 < args.count { jobs = cast(s32) string_to_int(args[i + 1]); i += 2; }
        else if a == "--clang-dir" && i + 1 < args.count { clang_dir = args[i + 1]; i += 2; }
        else if a == "--O1"        { opt = "-O1"; i += 1; }
        else if a == "--emit-only" { emit_only = true; i += 1; }
        else if a == "--frames" && i + 1 < args.count { frames = cast(u32) string_to_int(args[i + 1]); i += 2; }
        else if a == "--trace-reads" { runtime.trace_reads = true; i += 1; }
        else if a == "--log-stray"   { runtime.log_stray = true; i += 1; }
        else if a == "--screenshot" && i + 1 < args.count { runtime.screenshot_path = copy_string(args[i + 1]); i += 2; }
        else if a == "--press" && i + 1 < args.count {
            ok: bool;
            runtime.presses, ok = parse_presses(args[i + 1]);
            if !ok { print("--press: expected FRAME:BUTTON[+BUTTON],... (up down left right circle cross square triangle start select l1 r1 l2 r2)\n"); exit(2); }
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

    if command == "build" {
        tc: Toolchain;
        if !emit_only {
            found: bool;
            tc, found = find_toolchain(clang_dir);
            if !found {
                print("No build tools found; downloading them.\n");
                error: string;
                tc, found, error = install_toolchain((message: string) { print("  %\n", message); });
                if !found { print("%\n", error); exit(1); }
            }
            print("Toolchain: %\n", tc.clang);
        }
        r := recompile(*vd, .{build_dir = out, toolchain = tc, jobs = jobs, opt = opt, emit_only = emit_only, hooks_text = HOOKS_TXT});
        s := r.stats;
        print("Modules %, functions %, instructions %, C files %\n", r.modules, s.functions, s.instructions, r.c_files);
        print("Load delays emitted exactly %, into a branch %; branches in delay slots %; computed jumps %; BIOS stubs %\n",
              s.load_delay_fixed, s.load_delay_cti, s.cti_in_delay_slot, s.indirect_jumps, s.bios_stubs);
        print("Functions replaced by native code: %\n", s.hooked);
        print("Analysis %s, C %s", formatFloat(r.seconds_analysis, trailing_width = 2), formatFloat(r.seconds_emit, trailing_width = 2));
        if !emit_only  print(", compile %s (% files), link %s", formatFloat(r.seconds_compile, trailing_width = 1), r.compiled,
                             formatFloat(r.seconds_link, trailing_width = 2));
        print("\n");
        if !r.ok { print("Build failed:\n%\n", r.error); exit(1); }
        print("Built % in %\n", ifx emit_only then "C sources" else "game.dll", out);
        return;
    }

    if command == "run" || command == "play" {
        dll := tprint("%/game.dll", out);
        game, ok, error := load_game_dll(dll);
        if !ok { print("%\n", error); exit(1); }
        print("game.dll: % modules, % hooks\n", game.module_count, game.hook_names.count);
        runtime.max_frames = frames;
        init_ok, init_error := runtime_init(*vd, *game);
        if !init_ok { print("%\n", init_error); exit(1); }
        if command == "play"  runtime_play();
        else runtime_run();
        return;
    }
    usage();
}
