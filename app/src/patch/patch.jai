// The patch engine: no UI, no graphics. Shared by the GUI and the CLI.
#load "crc32.jai";
#load "sector.jai";
#load "bundle.jai";
#load "disc.jai";
#load "engine.jai";

// The bundle built into the executable (app/data/english.tkp at build time).
EMBEDDED_BUNDLE :: #run,host -> string {   // on the compiling machine, so a cross-compile works
    #import "Basic"; #import "File";
    path := tprint("%/../../data/english.tkp", #filepath);
    data, ok := read_entire_file(path);
    assert(ok, "Can't read the patch bundle %; run python -m tokipatch.bundle <game.cue>", path);
    return data;
};

// Standalone developer tools retain the beside-the-executable override.
// The launcher uses its explicit Control Panel selection in both modes.
load_bundle :: (override_path := "") -> Bundle, ok: bool, error: string, source: string {
    path := override_path;
    if !path.count {
        beside := path_combine(os_executable_folder(), "english.tkp");
        if os_path_kind(beside) == .FILE  path = beside;
    }
    if path.count {
        data, ok := read_entire_file(path);
        if !ok  return .{}, false, tprint("Couldn't read %", path), path;
        b, parsed, error := parse_bundle(data);
        return b, parsed, error, path;
    }
    b, parsed, error := parse_bundle(EMBEDDED_BUNDLE);
    return b, parsed, error, "built-in";
}
