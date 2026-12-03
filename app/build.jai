// Build the native patcher.
//
//   jai app/build.jai              optimized build of both programs (LLVM)
//   jai app/build.jai - debug      unoptimized, quick to compile: for working on
//                                  the UI only. The game it launches runs
//                                  choppily (its native code is in this exe,
//                                  unoptimized; measured 2026-11-30: frames
//                                  of 9-23 ms against 1.4-3.8 ms, most late)
//   jai app/build.jai - cli        only the command-line tool
//   jai app/build.jai - out=DIR    write the executables to DIR instead (e.g.
//                                  while the app in app/build is running)
// On macOS the CPU built for is the compiler's own: Apple Silicon by default,
// and Intel Macs with the compiler's x86_64 half (Rosetta on Apple Silicon):
//   arch -x86_64 jai app/build.jai
// (the programs run code at compile time, which must be the target's code).
// Each CPU gets its own release, never a universal binary.
//
// Output goes to app/build/ (on macOS app/build/macos-arm64/ or
// app/build/macos-x86_64/):
//   TokimekiPatcher.exe   the app (one self-contained file): the patcher, and
//                         the launcher that builds and runs the native PC
//                         version (native/, compiled in)
//   tokipatch-cli.exe     the same engine on the command line
// The patch bundle app/data/english.tkp is embedded in both; make it with:
//   python -m tokipatch.bundle <original game.cue>
// Fonts and shaders are baked into app/.build/gen first (bake.jai).

#import "Basic";
#import "Compiler";
#import "String";
#import "File";
#import "Sort";
#if OS == .WINDOWS {
    WR :: #import "Windows_Resources";
}

// Baking (FreeType, shader compilers) is only needed for the launcher, so a
// command-line-only build doesn't depend on those libraries.
#if OS == .WINDOWS {
    #load "bake.jai";
    #load "../native/shaders.jai";
}   // (macOS: bake.jai below)

build :: () {
    set_build_options_dc(.{do_output = false});
    args := get_build_options().compile_time_command_line;
    release  := !array_find(args, "debug");   // ("release" is still accepted: it's the default)
    cli_only := array_find(args, "cli");

    root := #filepath;   // app/
    cpu := CPU;   // the compiler's own: see the top of this file
    output_dir := tprint("%build", root);
    #if OS == .MACOS  output_dir = tprint("%build/macos-%", root, ifx cpu == .ARM64 then "arm64" else "x86_64");
    for args  if begins_with(it, "out=")  output_dir = slice(it, 4, it.count - 4);
    gen_dir := tprint("%.build/gen", root);
    make_directory_if_it_does_not_exist(output_dir, recursive = true);
    make_directory_if_it_does_not_exist(gen_dir, recursive = true);

    build_target("tokipatch-cli", tprint("%src/cli.jai", root), output_dir, release, gui = false, cpu);
    if cli_only  return;
    build_launcher(root, output_dir, gen_dir, release, cpu);
}

#if OS == .WINDOWS {
build_launcher :: (root: string, output_dir: string, gen_dir: string, release: bool, cpu: type_of(CPU)) {
    fonts := Font_Spec.[
        .{tprint("%assets/fonts/MPLUSRounded1c-Regular.subset.ttf", root),   .["ascii", "latin1", "punct"]},
        .{tprint("%assets/fonts/MPLUSRounded1c-Bold.subset.ttf", root),      .["ascii", "latin1", "punct", "kana", "kanji"]},
        .{tprint("%assets/fonts/MPLUSRounded1c-ExtraBold.subset.ttf", root), .["ascii", "punct", "kana", "kanji"]},
    ];
    ok := bake_font_atlas(fonts, tprint("%/fonts.tkfa", gen_dir));
    ok &&= compile_shader(tprint("%src/render/shaders.hlsl", root), "vs_main", "vs_4_0", tprint("%/ui_vs.cso", gen_dir));
    ok &&= compile_shader(tprint("%src/render/shaders.hlsl", root), "ps_main", "ps_4_0", tprint("%/ui_ps.cso", gen_dir));
    ok &&= make_icon(tprint("%/app.ico", gen_dir));
    ok &&= compile_native_shaders(compile_shader);   // the launcher also runs the game (native/)
    if !ok { compiler_report("Baking the app's assets failed."); return; }

    w := build_target("TokimekiPatcher", tprint("%src/gui.jai", root), output_dir, release, gui = true, cpu);
    if w {
        // Add the DPI manifest and the icon once the executable exists.
        exe := tprint("%/TokimekiPatcher.exe", output_dir);
        while true {
            message := compiler_wait_for_message();
            if message.kind == .PHASE {
                phase := cast(*Message_Phase) message;
                if phase.phase == .POST_WRITE_EXECUTABLE && !phase.executable_write_failed {
                    WR.add_manifest_to_executable(exe, .{dpi_aware = true, use_segment_heap = true});
                    WR.set_icon_by_filename(exe, tprint("%/app.ico", gen_dir));
                }
            }
            if message.kind == .COMPLETE  break;
        }
        compiler_end_intercept(w);
    }
}
} else {
#load "bake.jai";
build_launcher :: (root: string, output_dir: string, gen_dir: string, release: bool, cpu: type_of(CPU)) {
    // The Metal shaders (.metal) are embedded as source and compiled by the
    // system when the app starts, so nothing but the font atlas is baked.
    fonts := Font_Spec.[
        .{tprint("%assets/fonts/MPLUSRounded1c-Regular.subset.ttf", root),   .["ascii", "latin1", "punct"]},
        .{tprint("%assets/fonts/MPLUSRounded1c-Bold.subset.ttf", root),      .["ascii", "latin1", "punct", "kana", "kanji"]},
        .{tprint("%assets/fonts/MPLUSRounded1c-ExtraBold.subset.ttf", root), .["ascii", "punct", "kana", "kanji"]},
    ];
    if !bake_font_atlas(fonts, tprint("%/fonts.tkfa", gen_dir)) { compiler_report("Baking the app's assets failed."); return; }
    build_target("TokimekiPatcher", tprint("%src/gui.jai", root), output_dir, release, gui = true, cpu);
}
}

build_target :: (name: string, main_file: string, output_dir: string, release: bool, gui: bool, cpu: type_of(CPU)) -> Workspace {
    w := compiler_create_workspace(name);
    if !w { compiler_report("Couldn't create a workspace"); return 0; }
    options := get_build_options(w);
    copy_commonly_propagated_fields(get_build_options(), *options);
    options.output_executable_name = name;
    options.output_path = output_dir;
    options.cpu_target = cpu;
    // Jai's x64 backend makes only x86-64 code: arm64 builds use LLVM in debug too.
    if cpu == .ARM64  options.backend = .LLVM;
    if release {
        set_optimization(*options, .VERY_OPTIMIZED);
        options.backend = .LLVM;
    } else if gui {
        // The native port's libraries reinterpret the guest's 32-bit values
        // as signed and its 16-bit registers by casting (it's tested in
        // release builds, which don't check casts). A failed check is
        // printed (into last_play.log) instead of stopping the game.
        options.cast_bounds_check = .NONFATAL;
    }
    #if OS == .WINDOWS  if gui  options.additional_linker_arguments = .["/SUBSYSTEM:windows", "/ENTRY:mainCRTStartup"];
    set_build_options(options, w);
    if gui && OS == .WINDOWS  compiler_begin_intercept(w);
    // The launcher tells a debug build's player that the game will be slow.
    add_build_string(tprint("LAUNCHER_DEBUG_BUILD :: %;", !release), w);
    add_build_file(main_file, w);
    return ifx gui && OS == .WINDOWS then w else 0;
}

#run build();
