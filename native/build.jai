// Build the native port's tools.
//
//   jai native/build.jai              debug build
//   jai native/build.jai - release    optimized (LLVM)
//
// Output: native/.build/bin/tkn.exe (tkn on macOS and Linux; gitignored).
// The English bundle app/data/english.tkp, native/c/tk_runtime.h and the
// presenter's shaders (compiled here at build time only: d3dcompiler on
// Windows, glslc to SPIR-V on Linux) are embedded.

#import "Basic";
#import "Compiler";
#import "String";
#import "File";
#if OS == .WINDOWS || OS == .LINUX {
    #load "build_cache.jai";
    #load "shaders.jai";
}

build :: () {
    set_build_options_dc(.{do_output = false});
    args := get_build_options().compile_time_command_line;
    release := array_find(args, "release");
    root := #filepath;   // native/
    output_dir := tprint("%.build/bin", root);
    gen_dir := tprint("%.build/gen", root);
    make_directory_if_it_does_not_exist(output_dir, recursive = true);
    make_directory_if_it_does_not_exist(gen_dir, recursive = true);

    #if OS == .WINDOWS || OS == .LINUX {
        if !compile_native_shaders() { compiler_report("Compiling the presenter's shaders failed."); return; }
    }
    // (macOS: the Metal shaders are embedded as source and compiled when
    // the game starts.)

    w := compiler_create_workspace("tkn");
    if !w { compiler_report("Couldn't create a workspace"); return; }
    options := get_build_options(w);
    copy_commonly_propagated_fields(get_build_options(), *options);
    options.output_executable_name = "tkn";
    options.output_path = output_dir;
    if release {
        set_optimization(*options, .VERY_OPTIMIZED);
        options.backend = .LLVM;
    }
    #if CPU == .ARM64  options.backend = .LLVM;   // Jai's own backend makes only x86-64 code
    set_build_options(options, w);
    add_build_file(tprint("%src/tkn.jai", root), w);
}

#run build();
