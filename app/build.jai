// Build the native patcher.
//
//   jai app/build.jai              optimized build of both programs (LLVM)
//   jai app/build.jai - debug      unoptimized, quick to compile: for working on
//                                  the UI only. The game it launches runs
//                                  choppily (its native code is in this exe,
//                                  unoptimized; measured 2026-11-30: frames
//                                  of 9-23 ms against 1.4-3.8 ms, most late)
//   jai app/build.jai - cli        only the command-line tool
//   jai app/build.jai - assets     bake assets only (also checks the cache)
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
// On Linux (no .exe) the release package, TokimekiPatcher-linux-x86_64.AppImage,
// is made afterwards by tools/release/make_appimage.sh. Building on Linux
// needs glslc (shaderc) for the shaders.
// The patch bundle app/data/english.tkp is embedded in both; make it with:
//   python -m tokipatch.bundle <original game.cue>
// Cached assets go in app/.build/gen and native/.build/gen.

#import "Basic";
#import "Compiler";
#import "String";
#import "File";
#import "Process";
#import "File_Utilities";
#load "asset_list.jai";
#load "../native/build_cache.jai";
#if OS == .WINDOWS  WR :: #import "Windows_Resources";
#if OS == .WINDOWS || OS == .LINUX  #load "../native/shaders.jai";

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

    assets_only := array_find(args, "assets");
    if !assets_only  build_target("tokipatch-cli", tprint("%src/cli.jai", root), output_dir, release, gui = false, cpu);
    if cli_only  return;
    if !bake_assets(root, gen_dir) { compiler_report("Baking the app's assets failed."); return; }
    if !assets_only  build_launcher(root, output_dir, gen_dir, release, cpu);
}

// The baker runs on the host, even in debug builds. Compile it only if
// some work is needed, and never run an old binary after a failed build.
bake_assets :: (root: string, gen: string) -> bool {
    recipe := tprint("% % %", compiler_get_version_info(null), OS, CPU);
    common := asset_fingerprint(.[tprint("%bake.jai", root), tprint("%bake_assets.jai", root),
                                  tprint("%asset_list.jai", root), tprint("%build.jai", root)], recipe);
    if !common.count  return false;

    font_files: [..] string;
    for app_fonts(root)  array_add(*font_files, it.file);
    font_key := asset_fingerprint(font_files, common);
    font_stamp := tprint("%/fonts.stamp", gen);
    atlas := tprint("%/fonts.tkfa", gen);
    bake_fonts := !assets_current(font_stamp, font_key, .[atlas]);

    icon_key := common;
    icon_stamp := tprint("%/icons.stamp", gen);
    icons: [..] string;
    #if OS == .WINDOWS {
        array_add(*icons, tprint("%/app.ico", gen));
    } else {
        icon_key = asset_fingerprint(.[tprint("%src/render/png.jai", root), tprint("%src/patch/crc32.jai", root),
                                        tprint("%../native/src/toolchain/inflate.jai", root)], common);
        #if OS == .MACOS  array_add(*icons, tprint("%/app.icns", gen));
        else  for size: LINUX_ICON_SIZES  array_add(*icons, tprint("%/icon-%.png", gen, size));
    }
    bake_icons := !assets_current(icon_stamp, icon_key, icons);
    if bake_fonts || bake_icons {
        dir := tprint("%.build", root);
        w := build_target("bake-assets", tprint("%bake_assets.jai", root), dir, true, false, CPU, wait = true);
        if !w || !wait_for_executable(w)  return false;
        #if OS == .WINDOWS  exe := tprint("%/bake-assets.exe", dir);
        else  exe := tprint("%/bake-assets", dir);
        result := run_command(exe, ifx bake_fonts then "fonts" else "-", ifx bake_icons then "icons" else "-");
        if result.type != .EXITED || result.exit_code != 0  return false;
        if bake_fonts && !record_assets(font_stamp, font_key, .[atlas])  return false;
        if bake_icons && !record_assets(icon_stamp, icon_key, icons)  return false;
    }

    #if OS == .WINDOWS || OS == .LINUX {
        #if OS == .WINDOWS  ext :: "cso"; else ext :: "spv";
        hlsl := tprint("%src/render/shaders.hlsl", root);
        if !compile_shader_cached(hlsl, "vs_main", "vs_4_0", tprint("%/ui_vs.%", gen, ext))  return false;
        if !compile_shader_cached(hlsl, "ps_main", "ps_4_0", tprint("%/ui_ps.%", gen, ext))  return false;
        if !compile_native_shaders()  return false;
    }
    return true;
}

#if OS == .WINDOWS {
build_launcher :: (root: string, output_dir: string, gen_dir: string, release: bool, cpu: type_of(CPU)) {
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
#load "src/version.jai";

BUNDLE_NAME :: "Tokimeki Memorial English Patch";
BUNDLE_ID   :: "io.github.gothamor.tokimeki-memorial-english-patch";   // the project's page (app.jai, PROJECT_URL)

build_launcher :: (root: string, output_dir: string, gen_dir: string, release: bool, cpu: type_of(CPU)) {
    w := build_target("TokimekiPatcher", tprint("%src/gui.jai", root), output_dir, release, gui = true, cpu);
    if !w  return;
    written := wait_for_executable(w);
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

build_launcher :: (root: string, output_dir: string, gen_dir: string, release: bool, cpu: type_of(CPU)) {
    w := build_target("TokimekiPatcher", tprint("%src/gui.jai", root), output_dir, release, gui = true, cpu);
    if !w  return;
    written := wait_for_executable(w);
    // The release package, TokimekiPatcher-linux-x86_64.AppImage, is made by
    // tools/release/make_appimage.sh from this program and gen_dir's icons
    // (tools/release/build_posix.sh runs both; docs/releasing.md).
    if written && release  print("For the AppImage: tools/release/make_appimage.sh %\n", output_dir);
}

}

wait_for_executable :: (w: Workspace) -> bool {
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
    return written;
}

build_target :: (name: string, main_file: string, output_dir: string, release: bool, gui: bool, cpu: type_of(CPU), wait := false) -> Workspace {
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
    if gui || wait  compiler_begin_intercept(w);
    // The launcher tells a debug build's player that the game will be slow.
    if gui  add_build_string(tprint("LAUNCHER_DEBUG_BUILD :: %;", !release), w);
    add_build_file(main_file, w);
    return w;
}

#run build();
