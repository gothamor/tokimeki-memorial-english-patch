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
#if OS == .WINDOWS {
    #import "Windows";
    #import "d3d_compiler";
    #load "shaders.jai";
} else #if OS == .LINUX {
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

    #if OS == .WINDOWS {
        ok := compile_native_shaders(compile_shader);
        if !ok { compiler_report("Compiling the presenter's shaders failed."); return; }
    } else #if OS == .LINUX {
        ok := compile_native_shaders(compile_shader_spirv);
        if !ok { compiler_report("Compiling the presenter's shaders failed."); return; }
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

#if OS == .WINDOWS {
compile_shader :: (source_path: string, entry: string, target: string, out_path: string) -> bool {
    source, ok := read_entire_file(source_path);
    if !ok { log_error("Can't read %", source_path); return false; }
    flags := D3DCOMPILE.ENABLE_STRICTNESS | .OPTIMIZATION_LEVEL3;
    defines: [] string;
    bytecode, errors, hr := D3DCompile(source, source_path, defines, null, entry, target, xx flags, 0);
    if FAILED(hr) { log_error("Shader % (%) failed:\n%", entry, target, errors); return false; }
    return write_entire_file(out_path, bytecode);
}
}

#run build();
