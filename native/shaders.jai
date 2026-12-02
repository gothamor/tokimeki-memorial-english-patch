// The presenter's shaders, compiled with d3dcompiler at build time only
// (into native/.build/gen, which present_d3d11.jai embeds). Used by
// native/build.jai and by app/build.jai (the launcher contains the game).

compile_native_shaders :: (compile: (source: string, entry: string, target: string, out: string) -> bool) -> bool {
    root := #filepath;   // native/
    gen_dir := tprint("%.build/gen", root);
    make_directory_if_it_does_not_exist(gen_dir, recursive = true);
    hlsl := tprint("%src/render/present.hlsl", root);
    ok := compile(hlsl, "vs_main", "vs_4_0", tprint("%/present_vs.cso", gen_dir));
    ok &&= compile(hlsl, "ps_main", "ps_4_0", tprint("%/present_ps.cso", gen_dir));
    crt_hlsl := tprint("%src/render/crt.hlsl", root);
    ok &&= compile(crt_hlsl, "vs_main", "vs_4_0", tprint("%/crt_vs.cso", gen_dir));
    for string.["source", "signal", "encode", "decode", "phosphor", "blur_h", "blur_v", "hline", "screen"]
        ok &&= compile(crt_hlsl, tprint("ps_%", it), "ps_4_0", tprint("%/crt_%_ps.cso", gen_dir, it));
    beam_hlsl := tprint("%src/render/beam.hlsl", root);   // the CRT beam simulator
    ok &&= compile(beam_hlsl, "vs_main", "vs_4_0", tprint("%/beam_vs.cso", gen_dir));
    ok &&= compile(beam_hlsl, "ps_main", "ps_4_0", tprint("%/beam_ps.cso", gen_dir));
    overlay_hlsl := tprint("%src/render/overlay.hlsl", root);   // the settings page and notifications
    ok &&= compile(overlay_hlsl, "vs_main", "vs_4_0", tprint("%/overlay_vs.cso", gen_dir));
    ok &&= compile(overlay_hlsl, "ps_main", "ps_4_0", tprint("%/overlay_ps.cso", gen_dir));
    return ok;
}
