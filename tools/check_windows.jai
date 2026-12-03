// Type-checks the Windows programs on another system (a Mac), without
// building them: the launcher, tokipatch-cli, tkn and the tests. A change to
// shared code made on macOS is checked against the Windows side this way
// before it reaches the Windows box (where it still has to be built and run).
//
//   arch -x86_64 ~/bin/jai/bin/jai-macos tools/check_windows.jai
//
// It needs the compiler's x86-64 half (Rosetta on Apple Silicon): the
// programs run code at compile time, and that must be the target's code.
// D3D shaders can't be compiled off Windows, so missing .cso files are
// written empty (they are only build output; a Windows build compiles them
// again first). The font atlas is baked if it's missing.

#import "Basic";
#import "Compiler";
#import "String";
#import "File";
#import "File_Utilities";
#import "Sort";

#load "../app/bake.jai";

check :: () {
    set_build_options_dc(.{do_output = false});
    if CPU != .X64 {
        compiler_report("Run this with the compiler's x86-64 half: arch -x86_64 ~/bin/jai/bin/jai-macos tools/check_windows.jai");
        return;
    }
    root := tprint("%/..", #filepath);
    app_gen := tprint("%/app/.build/gen", root);
    native_gen := tprint("%/native/.build/gen", root);
    make_directory_if_it_does_not_exist(app_gen, recursive = true);
    make_directory_if_it_does_not_exist(native_gen, recursive = true);

    for string.["ui_vs", "ui_ps"]  placeholder(tprint("%/%.cso", app_gen, it));
    native_cso := string.["present_vs", "present_ps", "crt_vs", "crt_source_ps", "crt_signal_ps", "crt_encode_ps",
                          "crt_decode_ps", "crt_phosphor_ps", "crt_blur_h_ps", "crt_blur_v_ps", "crt_hline_ps",
                          "crt_screen_ps", "beam_vs", "beam_ps", "overlay_vs", "overlay_ps"];
    for native_cso  placeholder(tprint("%/%.cso", native_gen, it));
    atlas := tprint("%/fonts.tkfa", app_gen);
    if !file_exists(atlas) {
        fonts := Font_Spec.[
            .{tprint("%/app/assets/fonts/MPLUSRounded1c-Regular.subset.ttf", root),   .["ascii", "latin1", "punct"]},
            .{tprint("%/app/assets/fonts/MPLUSRounded1c-Bold.subset.ttf", root),      .["ascii", "latin1", "punct", "kana", "kanji"]},
            .{tprint("%/app/assets/fonts/MPLUSRounded1c-ExtraBold.subset.ttf", root), .["ascii", "punct", "kana", "kanji"]},
        ];
        if !bake_font_atlas(fonts, atlas) { compiler_report("Baking the font atlas failed."); return; }
    }

    target("TokimekiPatcher", tprint("%/app/src/gui.jai", root), "LAUNCHER_DEBUG_BUILD :: false;");
    target("tokipatch-cli", tprint("%/app/src/cli.jai", root));
    target("tkn", tprint("%/native/src/tkn.jai", root));
    for string.["engine_test", "save_test", "pictures_test", "settings_test", "crt_test"]
        target(it, tprint("%/app/tests/%.jai", root, it));
    target("recomp_test", tprint("%/native/tests/recomp_test.jai", root));
}

placeholder :: (path: string) {
    if !file_exists(path)  write_entire_file(path, "");
}

target :: (name: string, file: string, extra := "") {
    w := compiler_create_workspace(tprint("windows %", name));
    options := get_build_options(w);
    copy_commonly_propagated_fields(get_build_options(), *options);
    options.output_executable_name = name;
    options.os_target = .WINDOWS;
    options.cpu_target = .X64;
    options.output_type = .NO_OUTPUT;
    set_build_options(options, w);
    if extra.count  add_build_string(extra, w);
    add_build_file(file, w);
}

#run check();
