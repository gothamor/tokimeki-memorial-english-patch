// What tkn and the launcher (app/) share to build and start the game:
// where things go, whether game.dll is current, and the launcher's play
// mode (`TokimekiPatcher.exe --play <disc>`, the game in its own process).

default_saves_dir :: () -> string {
    appdata := env("APPDATA");
    if !appdata.count  appdata = ".";
    return copy_string(tprint("%\\TokimekiNative\\saves", appdata));
}

default_build_dir :: () -> string {
    local := env("LOCALAPPDATA");
    if !local.count  local = ".";
    return copy_string(tprint("%\\TokimekiNative\\build", local));
}

// The game's output (crash reports) when the launcher starts it.
default_play_log :: () -> string {
    local := env("LOCALAPPDATA");
    if !local.count  local = ".";
    return copy_string(tprint("%\\TokimekiNative\\last_play.log", local));
}

Game_Build_State :: enum u8 {
    MISSING;       // never built
    OUT_OF_DATE;   // built from other code: a newer English patch, other hooks, another runtime
    CURRENT;
}

// Whether `build_dir`'s game.dll was made from this disc and bundle. Loads
// the DLL to read its hash, then unloads it (so it can be rebuilt).
game_build_state :: (vd: *Virtual_Disc, build_dir: string) -> Game_Build_State, problem: string {
    expected, problem := expected_code_hash(vd, HOOKS_TXT);
    if problem  return .MISSING, problem;
    dll := tprint("%/game.dll", build_dir);
    if os_path_kind(dll) != .FILE  return .MISSING, "";
    game, ok := load_game_dll(dll);
    if !ok  return .OUT_OF_DATE, "";
    FreeLibrary(game.handle);
    return ifx game.code_hash == expected then Game_Build_State.CURRENT else .OUT_OF_DATE, "";
}

// The launcher's play mode: the disc's game.dll must be current (the
// launcher builds it first). Messages go to stdout, which the launcher
// points at default_play_log(); returns only on an error (the exit code).
play_built_game :: (disc_path: string, build_dir: string, saves_dir: string) -> s32 {
    bundle, bundle_ok, bundle_error := load_bundle();
    if !bundle_ok { print("The English patch data is unusable: %\n", bundle_error); return 1; }
    check := check_disc(disc_path, *bundle);
    vd, vd_ok, vd_error := vdisc_open(*check, *bundle);
    if !vd_ok { print("%\n", vd_error); return 1; }
    print("Disc: % (%)\n", check.disc.track1_path, ifx vd.patch then "original, English applied in memory" else "already English");
    expected, hash_problem := expected_code_hash(*vd, HOOKS_TXT);
    if hash_problem { print("%\n", hash_problem); return 1; }
    dll := copy_string(tprint("%/game.dll", build_dir));
    game, ok, error := load_game_dll(dll);
    if !ok { print("%\n", error); return 1; }
    if game.code_hash != expected { print("% doesn't match this disc and patch; build it again\n", dll); return 1; }
    runtime.memcards.saves_dir = saves_dir;
    print("game.dll: % modules, % hooks\nMemory cards: %\n", game.module_count, game.hook_names.count, saves_dir);
    init_ok, init_error := runtime_init(*vd, *game);
    if !init_ok { print("%\n", init_error); return 1; }
    runtime_play();   // ends the process
    return 0;
}
