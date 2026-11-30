// Build the native port's tools.
//
//   jai native/build.jai              debug build
//   jai native/build.jai - release    optimized (LLVM)
//
// Output: native/.build/bin/tkn.exe (gitignored). The English bundle
// app/data/english.tkp, native/c/tk_runtime.h and the presenter's shaders
// (compiled here with d3dcompiler, at build time only) are embedded.

#import "Basic";
#import "Compiler";
#import "String";
#import "File";
#import "Windows";
#import "d3d_compiler";

build :: () {
    set_build_options_dc(.{do_output = false});
    args := get_build_options().compile_time_command_line;
    release := array_find(args, "release");
    root := #filepath;   // native/
    output_dir := tprint("%.build/bin", root);
    gen_dir := tprint("%.build/gen", root);
    make_directory_if_it_does_not_exist(output_dir, recursive = true);
    make_directory_if_it_does_not_exist(gen_dir, recursive = true);

    hlsl := tprint("%src/render/present.hlsl", root);
    ok := compile_shader(hlsl, "vs_main", "vs_4_0", tprint("%/present_vs.cso", gen_dir));
    ok &&= compile_shader(hlsl, "ps_main", "ps_4_0", tprint("%/present_ps.cso", gen_dir));
    hw_hlsl := tprint("%src/render/hw.hlsl", root);
    ok &&= compile_shader(hw_hlsl, "vs_main", "vs_4_0", tprint("%/hw_vs.cso", gen_dir));
    ok &&= compile_shader(hw_hlsl, "ps_main", "ps_4_0", tprint("%/hw_ps.cso", gen_dir));
    crt_hlsl := tprint("%src/render/crt.hlsl", root);
    ok &&= compile_shader(crt_hlsl, "vs_main", "vs_4_0", tprint("%/crt_vs.cso", gen_dir));
    for string.["source", "signal", "encode", "decode", "phosphor", "blur_h", "blur_v", "hline", "screen"]
        ok &&= compile_shader(crt_hlsl, tprint("ps_%", it), "ps_4_0", tprint("%/crt_%_ps.cso", gen_dir, it));
    if !ok { compiler_report("Compiling the presenter's shaders failed."); return; }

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
    set_build_options(options, w);
    add_build_file(tprint("%src/tkn.jai", root), w);
}

compile_shader :: (source_path: string, entry: string, target: string, out_path: string) -> bool {
    source, ok := read_entire_file(source_path);
    if !ok { log_error("Can't read %", source_path); return false; }
    flags := D3DCOMPILE.ENABLE_STRICTNESS | .OPTIMIZATION_LEVEL3;
    defines: [] string;
    bytecode, errors, hr := D3DCompile(source, source_path, defines, null, entry, target, xx flags, 0);
    if FAILED(hr) { log_error("Shader % (%) failed:\n%", entry, target, errors); return false; }
    return write_entire_file(out_path, bytecode);
}

#run build();
