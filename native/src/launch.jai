// What tkn and the launcher (app/) share to build and start the game:
// where things go, whether game.dll is current, and the launcher's play
// mode (`TokimekiPatcher.exe --play <disc>`, the game in its own process).

default_saves_dir :: () -> string { return native_path(.SETTINGS, "saves"); }

// On macOS one folder per CPU, so the Apple Silicon and Intel launchers
// (one under Rosetta) don't rebuild over each other.
#if OS == .WINDOWS  default_build_dir :: () -> string { return native_path(.LOCAL, "build"); }
else #if CPU == .ARM64  default_build_dir :: () -> string { return native_path(.LOCAL, "build/arm64"); }
else                default_build_dir :: () -> string { return native_path(.LOCAL, "build/x86_64"); }

// The game's output (crash reports) when the launcher starts it.
default_play_log :: () -> string { return native_path(.LOGS, "last_play.log"); }

// `name` in the native version's folder of that kind (heap).
native_path :: (kind: App_Folder, name: string) -> string {
    base := app_folder(kind);
    if !base.count  base = ".";
    return copy_string(path_combine(path_combine(base, "TokimekiNative"), name));
}

Game_Build_State :: enum u8 {
    MISSING;       // never built
    OUT_OF_DATE;   // built from other code: a newer English patch, other hooks, another runtime
    CURRENT;
}

// Whether `build_dir`'s game library was made from this disc and bundle.
// Windows loads game.dll to read its hash, then unloads it (so it can be
// rebuilt); macOS and Linux read the hash file the build writes beside
// game.dylib/game.so
// (dlclose may leave a library loaded).
game_build_state :: (expected: string, build_dir: string) -> Game_Build_State {
    dll := tprint("%/%", build_dir, GAME_LIBRARY);
    if os_path_kind(dll) != .FILE  return .MISSING;
    #if OS == .WINDOWS {
        game, ok := load_game_dll(dll);
        if !ok  return .OUT_OF_DATE;
        defer library_close(game.handle);
        hash := game.code_hash;
    } else {
        hash, ok := read_entire_file(tprint("%/%", build_dir, GAME_HASH_FILE),, temp);
        if !ok  return .OUT_OF_DATE;
        hash = trim(hash);
    }
    return ifx hash == expected then Game_Build_State.CURRENT else .OUT_OF_DATE;
}

// The launcher's play mode: the disc's game.dll must be current (the
// launcher builds it first). Messages go to stdout, which the launcher
// points at default_play_log(); returns only on an error (the exit code).
play_built_game :: (disc_path: string, build_dir: string, saves_dir: string, source := "", fingerprint := "", load_slot: s32 = 0) -> s32 {
    bundle: Bundle;
    bundle_ok: bool;
    bundle_error: string;
    if source == "built-in"  bundle, bundle_ok, bundle_error = parse_bundle(EMBEDDED_BUNDLE);
    else                     bundle, bundle_ok, bundle_error = load_bundle(source);
    if !bundle_ok { print("The English patch data is unusable: %\n", bundle_error); return 1; }
    if fingerprint.count && sha256_hex(bundle.raw.data, bundle.raw.count) != fingerprint {
        print("The selected translation changed. Select it again in Control Panel.\n");
        return 1;
    }
    print("Translation: % (%)\n", source, translation_id_short(*bundle));
    check := check_disc(disc_path, *bundle);
    vd, vd_ok, vd_error := vdisc_open(*check, *bundle);
    if !vd_ok { print("%\n", vd_error); return 1; }
    print("Disc: % (%)\n", check.disc.track1_path, ifx vd.patch then "original, English applied in memory" else "already English");
    expected, hash_problem := expected_code_hash(*vd, HOOKS_TXT);
    if hash_problem { print("%\n", hash_problem); return 1; }
    dll := copy_string(tprint("%/%", build_dir, GAME_LIBRARY));
    game, ok, error := load_game_dll(dll);
    if !ok { print("%\n", error); return 1; }
    if game.code_hash != expected { print("% doesn't match this disc and patch; build it again\n", dll); return 1; }
    runtime.memcards.saves_dir = saves_dir;
    print("%: % modules, % hooks\nMemory cards: %\n", GAME_LIBRARY, game.module_count, game.hook_names.count, saves_dir);
    init_ok, init_error := runtime_init(*vd, *game);
    if !init_ok { print("%\n", init_error); return 1; }
    if load_slot {
        loaded, problem := state_resume(load_slot);
        if !loaded { print("Couldn't load slot %: %\n", load_slot, problem); return 1; }
    }
    runtime_play(ifx load_slot then runtime.tk.r[31] else 0);   // ends the process
    return 0;
}
