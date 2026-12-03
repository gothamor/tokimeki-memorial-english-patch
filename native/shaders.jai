// The presenter's shaders, compiled at build time only (into
// native/.build/gen, which the presenter embeds): with d3dcompiler to .cso
// on Windows, with glslc's HLSL front end to SPIR-V (.spv) for Vulkan on
// Linux, from the same .hlsl files. Used by native/build.jai and by
// app/build.jai (the launcher contains the game).

compile_native_shaders :: (compile: (source: string, entry: string, target: string, out: string) -> bool) -> bool {
    #if OS == .LINUX  ext :: "spv"; else ext :: "cso";
    root := #filepath;   // native/
    gen_dir := tprint("%.build/gen", root);
    make_directory_if_it_does_not_exist(gen_dir, recursive = true);
    hlsl := tprint("%src/render/present.hlsl", root);
    ok := compile(hlsl, "vs_main", "vs_4_0", tprint("%/present_vs.%", gen_dir, ext));
    ok &&= compile(hlsl, "ps_main", "ps_4_0", tprint("%/present_ps.%", gen_dir, ext));
    crt_hlsl := tprint("%src/render/crt.hlsl", root);
    ok &&= compile(crt_hlsl, "vs_main", "vs_4_0", tprint("%/crt_vs.%", gen_dir, ext));
    for string.["source", "signal", "encode", "decode", "phosphor", "blur_h", "blur_v", "hline", "screen"]
        ok &&= compile(crt_hlsl, tprint("ps_%", it), "ps_4_0", tprint("%/crt_%_ps.%", gen_dir, it, ext));
    beam_hlsl := tprint("%src/render/beam.hlsl", root);   // the CRT beam simulator
    ok &&= compile(beam_hlsl, "vs_main", "vs_4_0", tprint("%/beam_vs.%", gen_dir, ext));
    ok &&= compile(beam_hlsl, "ps_main", "ps_4_0", tprint("%/beam_ps.%", gen_dir, ext));
    overlay_hlsl := tprint("%src/render/overlay.hlsl", root);   // the settings page and notifications
    ok &&= compile(overlay_hlsl, "vs_main", "vs_4_0", tprint("%/overlay_vs.%", gen_dir, ext));
    ok &&= compile(overlay_hlsl, "ps_main", "ps_4_0", tprint("%/overlay_ps.%", gen_dir, ext));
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
compile_shader_spirv :: (source_path: string, entry: string, target: string, out_path: string) -> bool {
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
