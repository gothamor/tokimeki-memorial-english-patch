// What tools/check_os.jai and tools/check_windows.jai share: type-checking
// the programs for another system without building them (the launcher,
// tokipatch-cli, tkn and the tests), so a change to shared code made on one
// system is checked against the others before it reaches them (where it
// still has to be built and run).
//
// The programs run code at compile time, and that must be the target CPU's
// code, so every check is for x86-64 and needs an x86-64 compiler (on Apple
// Silicon its x86-64 half, under Rosetta). Shaders that can't be compiled
// here (D3D's .cso off Windows, SPIR-V without glslc) are written empty
// when missing: they're only build output, and a real build compiles them
// again first. The font atlas is baked if it's missing.

#import "Basic";
#import "Compiler";
#import "String";
#import "File";
#import "File_Utilities";
#import "Sort";

#load "../app/bake.jai";

NATIVE_SHADERS :: string.["present_vs", "present_ps", "crt_vs", "crt_source_ps", "crt_signal_ps", "crt_encode_ps",
                          "crt_decode_ps", "crt_phosphor_ps", "crt_blur_h_ps", "crt_blur_v_ps", "crt_hline_ps",
                          "crt_screen_ps", "beam_vs", "beam_ps", "overlay_vs", "overlay_ps"];

// `systems`: "windows", "macos", "linux". False if it couldn't start.
check_systems :: (systems: [] string) -> bool {
    set_build_options_dc(.{do_output = false});
    if CPU != .X64 {
        compiler_report("Run this with an x86-64 compiler (on Apple Silicon: arch -x86_64 ~/bin/jai/bin/jai-macos ...)");
        return false;
    }
    root := tprint("%/..", #filepath);
    app_gen := tprint("%/app/.build/gen", root);
    native_gen := tprint("%/native/.build/gen", root);
    make_directory_if_it_does_not_exist(app_gen, recursive = true);
    make_directory_if_it_does_not_exist(native_gen, recursive = true);

    atlas := tprint("%/fonts.tkfa", app_gen);
    if !file_exists(atlas) {
        fonts := Font_Spec.[
            .{tprint("%/app/assets/fonts/MPLUSRounded1c-Regular.subset.ttf", root),   .["ascii", "latin1", "punct"]},
            .{tprint("%/app/assets/fonts/MPLUSRounded1c-Bold.subset.ttf", root),      .["ascii", "latin1", "punct", "kana", "kanji"]},
            .{tprint("%/app/assets/fonts/MPLUSRounded1c-ExtraBold.subset.ttf", root), .["ascii", "punct", "kana", "kanji"]},
        ];
        if !bake_font_atlas(fonts, atlas) { compiler_report("Baking the font atlas failed."); return false; }
    }

    for system: systems {
        os: Operating_System_Tag;
        if system == {
          case "windows";
            os = .WINDOWS;
            for string.["ui_vs", "ui_ps"]  placeholder(tprint("%/%.cso", app_gen, it));
            for NATIVE_SHADERS  placeholder(tprint("%/%.cso", native_gen, it));
          case "linux";
            os = .LINUX;
            for string.["ui_vs", "ui_ps"]  placeholder(tprint("%/%.spv", app_gen, it));
            for NATIVE_SHADERS  placeholder(tprint("%/%.spv", native_gen, it));
            for size: s32.[16, 24, 32, 48, 64, 128, 256, 512]  placeholder(tprint("%/icon-%.png", app_gen, size));
          case "macos";
            os = .MACOS;   // (Metal shaders are embedded as source)
          case;
            compiler_report(tprint("Unknown system \"%\": windows, macos or linux", system));
            return false;
        }
        // Jai's Objective_C module asks the Objective-C runtime about AppKit's
        // classes at compile time, so the macOS launcher can only be checked
        // on a Mac; its CLI, tkn and the tests can be checked anywhere.
        if os == .MACOS && OS != .MACOS  print("(macOS: the launcher is skipped: it can only be checked on a Mac)\n");
        else  target(os, system, "TokimekiPatcher", tprint("%/app/src/gui.jai", root), "LAUNCHER_DEBUG_BUILD :: false;");
        target(os, system, "tokipatch-cli", tprint("%/app/src/cli.jai", root));
        target(os, system, "tkn", tprint("%/native/src/tkn.jai", root));
        for string.["engine_test", "save_test", "pictures_test", "settings_test", "crt_test"]
            target(os, system, it, tprint("%/app/tests/%.jai", root, it));
        target(os, system, "recomp_test", tprint("%/native/tests/recomp_test.jai", root));
        if os == .LINUX  target(os, system, "alsa_test", tprint("%/native/tests/alsa_test.jai", root));
    }
    return true;
}

#scope_file

placeholder :: (path: string) {
    if !file_exists(path)  write_entire_file(path, "");
}

target :: (os: Operating_System_Tag, system: string, name: string, file: string, extra := "") {
    w := compiler_create_workspace(tprint("% %", system, name));
    options := get_build_options(w);
    copy_commonly_propagated_fields(get_build_options(), *options);
    options.output_executable_name = name;
    options.os_target = os;
    options.cpu_target = .X64;
    options.output_type = .NO_OUTPUT;
    set_build_options(options, w);
    if extra.count  add_build_string(extra, w);
    add_build_file(file, w);
}
