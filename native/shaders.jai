// The presenter's shaders, compiled at build time only (into
// native/.build/gen, which the presenter embeds): with d3dcompiler to .cso
// on Windows, with glslc's HLSL front end to SPIR-V (.spv) for Vulkan on
// Linux, from the same .hlsl files. Used by native/build.jai and by
// app/build.jai (the launcher contains the game).

// Both builds share the same cache and compiler flags. Each entry point
// has its own output. The HLSL files are self-contained (no includes).
shader_tool_version: string;

compile_shader_cached :: (source: string, entry: string, profile: string, out: string) -> bool {
    if !shader_tool_version.count {
        #if OS == .LINUX {
            result, version := run_command("glslc", "--version", capture_and_return_output = true);
            if result.type != .EXITED || result.exit_code != 0 {
                log_error("Can't run glslc --version. Install glslc (shaderc) to build for Linux.");
                return false;
            }
            shader_tool_version = copy_string(version);
        } else  shader_tool_version = "d3dcompiler";
    }
    recipe := tprint("% % % %", compiler_get_version_info(null), shader_tool_version, entry, profile);
    key := asset_fingerprint(.[source, tprint("%shaders.jai", #filepath)], recipe);
    stamp := tprint("%.stamp", out);
    if assets_current(stamp, key, .[out])  return true;
    if !compile_shader(source, entry, profile, out)  return false;
    return record_assets(stamp, key, .[out]);
}

compile_native_shaders :: () -> bool {
    #if OS == .LINUX  ext :: "spv"; else ext :: "cso";
    root := #filepath;   // native/
    gen_dir := tprint("%.build/gen", root);
    make_directory_if_it_does_not_exist(gen_dir, recursive = true);
    hlsl := tprint("%src/render/present.hlsl", root);
    ok := compile_shader_cached(hlsl, "vs_main", "vs_4_0", tprint("%/present_vs.%", gen_dir, ext));
    ok &&= compile_shader_cached(hlsl, "ps_main", "ps_4_0", tprint("%/present_ps.%", gen_dir, ext));
    crt_hlsl := tprint("%src/render/crt.hlsl", root);
    ok &&= compile_shader_cached(crt_hlsl, "vs_main", "vs_4_0", tprint("%/crt_vs.%", gen_dir, ext));
    for string.["source", "signal", "encode", "decode", "phosphor", "blur_h", "blur_v", "hline", "screen"]
        ok &&= compile_shader_cached(crt_hlsl, tprint("ps_%", it), "ps_4_0", tprint("%/crt_%_ps.%", gen_dir, it, ext));
    beam_hlsl := tprint("%src/render/beam.hlsl", root);   // the CRT beam simulator
    ok &&= compile_shader_cached(beam_hlsl, "vs_main", "vs_4_0", tprint("%/beam_vs.%", gen_dir, ext));
    ok &&= compile_shader_cached(beam_hlsl, "ps_main", "ps_4_0", tprint("%/beam_ps.%", gen_dir, ext));
    overlay_hlsl := tprint("%src/render/overlay.hlsl", root);   // the settings page and notifications
    ok &&= compile_shader_cached(overlay_hlsl, "vs_main", "vs_4_0", tprint("%/overlay_vs.%", gen_dir, ext));
    ok &&= compile_shader_cached(overlay_hlsl, "ps_main", "ps_4_0", tprint("%/overlay_ps.%", gen_dir, ext));
    return ok;
}

#if OS == .LINUX {
#import "Process";

// HLSL to SPIR-V with glslc (shaderc; the Vulkan SDK or the distro's
// `glslc`/`shaderc` package). The binding bases keep t#, s# and b#
// registers apart (without them t0, s0 and b0 all land on binding 0, which
// spirv-val doesn't catch): cbuffer b# -> binding #, texture t# -> 2 + #,
// sampler s# -> 4 + #. The Vulkan code binds the same numbers
// (platform/vulkan/vk_common.jai, VK_BINDING_*). glslang defines VULKAN
// itself; the shaders don't use it.
compile_shader :: (source_path: string, entry: string, target: string, out_path: string) -> bool {
    stage := ifx begins_with(target, "vs") then "vert" else "frag";
    result, output, errors := run_command("glslc", "-x", "hlsl", tprint("-fshader-stage=%", stage),
        tprint("-fentry-point=%", entry), "-fhlsl-iomap", "-fauto-map-locations",
        "-fcbuffer-binding-base", "0", "-ftexture-binding-base", "2", "-fsampler-binding-base", "4",
        "-O", "-o", out_path, source_path, capture_and_return_output = true);
    if result.type == .FAILED_TO_LAUNCH {
        log_error("Can't run glslc: install shaderc (Debian/Ubuntu/Mint: sudo apt install glslc; Fedora: glslc; Arch: shaderc).");
        return false;
    }
    if result.exit_code != 0 {
        log_error("Shader % in % failed:\n%\n%", entry, source_path, output, errors);
        return false;
    }
    return true;
}
}

#if OS == .WINDOWS {
#import "Windows";
#import "d3d_compiler";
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
