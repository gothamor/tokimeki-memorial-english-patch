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
// app/build/macos-x86_64/, on Linux app/build/linux-x86_64/):
//   TokimekiPatcher.exe   the app (one self-contained file): the patcher, and
//                         the launcher that builds and runs the native PC
//                         version (native/, compiled in)
//   tokipatch-cli.exe     the same engine on the command line
// On macOS (no .exe) also "Tokimeki Memorial English Patch.app", the app as
// a bundle (Info.plist, the icon, ad-hoc signed), and in release builds
// TokimekiPatcher-macos-arm64.zip (or -x86_64.zip) with it, for a release.
// On Linux (no .exe) the release build also writes
// TokimekiPatcher-linux-x86_64.tar.gz: the app, the icons and a README
// (not the CLI: releases ship only the app). Building on Linux needs glslc
// (shaderc) for the shaders.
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
}   // (macOS and Linux: bake.jai below)

build :: () {
    set_build_options_dc(.{do_output = false});
    args := get_build_options().compile_time_command_line;
    release  := !array_find(args, "debug");   // ("release" is still accepted: it's the default)
    cli_only := array_find(args, "cli");

    root := #filepath;   // app/
    cpu := CPU;   // the compiler's own: see the top of this file
    output_dir := tprint("%build", root);
    #if OS == .MACOS  output_dir = tprint("%build/macos-%", root, ifx cpu == .ARM64 then "arm64" else "x86_64");
    #if OS == .LINUX  output_dir = tprint("%build/linux-%", root, ifx cpu == .ARM64 then "arm64" else "x86_64");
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
} else #if OS == .MACOS {
#load "bake.jai";
#load "src/version.jai";
#import "Process";
#import "File_Utilities";

BUNDLE_NAME :: "Tokimeki Memorial English Patch";
BUNDLE_ID   :: "io.github.gothamor.tokimeki-memorial-english-patch";   // the project's page (app.jai, PROJECT_URL)

build_launcher :: (root: string, output_dir: string, gen_dir: string, release: bool, cpu: type_of(CPU)) {
    // The Metal shaders (.metal) are embedded as source and compiled by the
    // system when the app starts, so nothing but the font atlas is baked.
    fonts := Font_Spec.[
        .{tprint("%assets/fonts/MPLUSRounded1c-Regular.subset.ttf", root),   .["ascii", "latin1", "punct"]},
        .{tprint("%assets/fonts/MPLUSRounded1c-Bold.subset.ttf", root),      .["ascii", "latin1", "punct", "kana", "kanji"]},
        .{tprint("%assets/fonts/MPLUSRounded1c-ExtraBold.subset.ttf", root), .["ascii", "punct", "kana", "kanji"]},
    ];
    if !bake_font_atlas(fonts, tprint("%/fonts.tkfa", gen_dir)) { compiler_report("Baking the app's assets failed."); return; }
    if !make_icns(tprint("%/app.icns", gen_dir)) { compiler_report("Making the app's icon failed."); return; }
    w := build_target("TokimekiPatcher", tprint("%src/gui.jai", root), output_dir, release, gui = true, cpu);
    if !w  return;
    written := false;
    while true {
        message := compiler_wait_for_message();
        if message.kind == .PHASE {
            phase := cast(*Message_Phase) message;
            if phase.phase == .POST_WRITE_EXECUTABLE && !phase.executable_write_failed  written = true;
        }
        if message.kind == .COMPLETE  break;
    }
    compiler_end_intercept(w);
    if written && !make_bundle(output_dir, gen_dir, release, cpu)  compiler_report("Making the app bundle failed.");
}

// The .app: Contents/MacOS/TokimekiPatcher (a copy of the executable),
// Contents/Resources/app.icns, Contents/Info.plist; signed ad hoc (there's
// no developer ID: a player opens it once with right-click > Open). A
// release build also zips it with ditto, which keeps the signature.
make_bundle :: (output_dir: string, gen_dir: string, release: bool, cpu: type_of(CPU)) -> bool {
    app := tprint("%/%.app", output_dir, BUNDLE_NAME);
    run_command("rm", "-rf", app);
    contents := tprint("%/Contents", app);
    make_directory_if_it_does_not_exist(tprint("%/MacOS", contents), recursive = true);
    make_directory_if_it_does_not_exist(tprint("%/Resources", contents), recursive = true);
    if !copy_file(tprint("%/TokimekiPatcher", output_dir), tprint("%/MacOS/TokimekiPatcher", contents))  return false;
    run_command("chmod", "755", tprint("%/MacOS/TokimekiPatcher", contents));
    if !copy_file(tprint("%/app.icns", gen_dir), tprint("%/Resources/app.icns", contents))  return false;
    plist := tprint(INFO_PLIST, BUNDLE_NAME, BUNDLE_ID, APP_VERSION, APP_VERSION);
    if !write_entire_file(tprint("%/Info.plist", contents), plist)  return false;
    result := run_command("codesign", "--force", "--sign", "-", "--timestamp=none", app);
    if result.exit_code != 0 { print("codesign failed\n"); return false; }
    if release {
        zip := tprint("%/TokimekiPatcher-macos-%.zip", output_dir, ifx cpu == .ARM64 then "arm64" else "x86_64");
        file_delete(zip);
        result = run_command("ditto", "-c", "-k", "--norsrc", "--noextattr", "--noacl", "--keepParent", app, zip);   // no ._ files for the build's extended attributes
        if result.exit_code != 0 { print("ditto failed\n"); return false; }
    }
    return true;
}

INFO_PLIST :: #string PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>     <string>en</string>
    <key>CFBundleDisplayName</key>           <string>%1</string>
    <key>CFBundleName</key>                  <string>Tokimeki</string>
    <key>CFBundleExecutable</key>            <string>TokimekiPatcher</string>
    <key>CFBundleIconFile</key>              <string>app.icns</string>
    <key>CFBundleIdentifier</key>            <string>%2</string>
    <key>CFBundleInfoDictionaryVersion</key> <string>6.0</string>
    <key>CFBundlePackageType</key>           <string>APPL</string>
    <key>CFBundleShortVersionString</key>    <string>%3</string>
    <key>CFBundleVersion</key>               <string>%4</string>
    <key>LSMinimumSystemVersion</key>        <string>13.0</string>
    <key>LSApplicationCategoryType</key>     <string>public.app-category.games</string>
    <key>NSHighResolutionCapable</key>       <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key> <true/>
    <key>NSPrincipalClass</key>              <string>NSApplication</string>
</dict>
</plist>
PLIST

} else #if OS == .LINUX {
#load "bake.jai";
#load "../native/shaders.jai";
#load "src/version.jai";
#import "Process";
#import "File_Utilities";

build_launcher :: (root: string, output_dir: string, gen_dir: string, release: bool, cpu: type_of(CPU)) {
    fonts := Font_Spec.[
        .{tprint("%assets/fonts/MPLUSRounded1c-Regular.subset.ttf", root),   .["ascii", "latin1", "punct"]},
        .{tprint("%assets/fonts/MPLUSRounded1c-Bold.subset.ttf", root),      .["ascii", "latin1", "punct", "kana", "kanji"]},
        .{tprint("%assets/fonts/MPLUSRounded1c-ExtraBold.subset.ttf", root), .["ascii", "punct", "kana", "kanji"]},
    ];
    ok := bake_font_atlas(fonts, tprint("%/fonts.tkfa", gen_dir));
    ok &&= compile_shader_spirv(tprint("%src/render/shaders.hlsl", root), "vs_main", "vs_4_0", tprint("%/ui_vs.spv", gen_dir));
    ok &&= compile_shader_spirv(tprint("%src/render/shaders.hlsl", root), "ps_main", "ps_4_0", tprint("%/ui_ps.spv", gen_dir));
    ok &&= make_png_icons(gen_dir);
    ok &&= compile_native_shaders(compile_shader_spirv);   // the launcher also runs the game (native/)
    if !ok { compiler_report("Baking the app's assets failed."); return; }
    w := build_target("TokimekiPatcher", tprint("%src/gui.jai", root), output_dir, release, gui = true, cpu);
    if !w  return;
    written := false;
    while true {
        message := compiler_wait_for_message();
        if message.kind == .PHASE {
            phase := cast(*Message_Phase) message;
            if phase.phase == .POST_WRITE_EXECUTABLE && !phase.executable_write_failed  written = true;
        }
        if message.kind == .COMPLETE  break;
    }
    compiler_end_intercept(w);
    if written && release && !make_release_tarball(output_dir, gen_dir, cpu)  compiler_report("Making the release archive failed.");
}

// TokimekiPatcher-linux-x86_64.tar.gz: a folder with the app, the icons
// and a README (no CLI: releases ship only the app; install_linux.jai copies
// the CLI only when it's beside the app). No .desktop file: one needs the program's absolute
// path, so the app's "Install on this PC" writes it (install_linux.jai).
make_release_tarball :: (output_dir: string, gen_dir: string, cpu: type_of(CPU)) -> bool {
    arch := ifx cpu == .ARM64 then "arm64" else "x86_64";
    name := tprint("TokimekiPatcher-linux-%", arch);
    stage := tprint("%/%", output_dir, name);
    run_command("rm", "-rf", stage);
    make_directory_if_it_does_not_exist(tprint("%/icons", stage), recursive = true);
    for string.["TokimekiPatcher"] {
        if !copy_file(tprint("%/%", output_dir, it), tprint("%/%", stage, it))  return false;
        run_command("chmod", "755", tprint("%/%", stage, it));
    }
    for LINUX_ICON_SIZES  if !copy_file(tprint("%/icon-%.png", gen_dir, it), tprint("%/icons/icon-%.png", stage, it))  return false;
    readme := replace(README_FILE, "@VERSION@", APP_VERSION);
    if !write_entire_file(tprint("%/README.txt", stage), readme)  return false;
    tarball := tprint("%.tar.gz", name);
    file_delete(tprint("%/%", output_dir, tarball));
    result := run_command("tar", "-czf", tarball, "--owner=0", "--group=0", name, working_directory = output_dir);
    run_command("rm", "-rf", stage);
    if result.exit_code != 0 { print("tar failed\n"); return false; }
    return true;
}

// A desktop entry needs the program's full path, which isn't known until
// the archive is unpacked: the app's own "Install on this PC" writes one
// (with the icons) where the player keeps it.
README_FILE :: #string README
Tokimeki Memorial English Patch @VERSION@ for Linux (x86-64)

Start it with:   ./TokimekiPatcher
(or double-click TokimekiPatcher in your file manager)

To keep it in your applications menu, open Start > "Install on this PC..."
in the app. It installs for you only, in ~/.local/share/tokimeki-patcher;
no password needed. Uninstall it from the same place.

Needs: a 64-bit Linux with glibc 2.34 or later, a Vulkan 1.2 driver
(Mesa, NVIDIA or AMD), X11 or Wayland. Building the PC version needs
clang; the app tells you how to install it.
README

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
    // Linux: libc, libm, libdl, libpthread only. Everything graphical and
    // the sound are loaded with dlopen when needed (docs/native-app.md
    // "On Linux"), so one binary starts on any distro.
    set_build_options(options, w);
    if gui  compiler_begin_intercept(w);
    // The launcher tells a debug build's player that the game will be slow.
    add_build_string(tprint("LAUNCHER_DEBUG_BUILD :: %;", !release), w);
    add_build_file(main_file, w);
    return ifx gui then w else 0;
}

#run build();
