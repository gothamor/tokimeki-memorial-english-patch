// Build the native port's tools.
//
//   jai native/build.jai              debug build
//   jai native/build.jai - release    optimized (LLVM)
//
// Output: native/.build/bin/tkn.exe (gitignored). The English bundle
// app/data/english.tkp and native/c/tk_runtime.h are embedded.

#import "Basic";
#import "Compiler";
#import "String";
#import "File";

build :: () {
    set_build_options_dc(.{do_output = false});
    args := get_build_options().compile_time_command_line;
    release := array_find(args, "release");
    root := #filepath;   // native/
    output_dir := tprint("%.build/bin", root);
    make_directory_if_it_does_not_exist(output_dir, recursive = true);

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

#run build();
