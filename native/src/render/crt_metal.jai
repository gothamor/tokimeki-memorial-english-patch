// The CRT display on macOS: crt_d3d11.jai's procedures with Metal, the
// passes of crt.metal (crt.hlsl's twin) into RGBA16F targets, the last one
// into the caller's BGRA8 texture. The constants, the colour matrix and the
// picture's size come from crt_looks.jai, shared with Direct3D.
//
// Each pass is its own render encoder on the caller's command buffer. The
// targets are private (only the GPU touches them).

#scope_file

CRT_SOURCE :: #run,host -> string {   // embedded: compiled at startup (no Metal toolchain needed)
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/crt.metal", #filepath));
    assert(ok, "Missing crt.metal");
    return data;
};

CRT_FUNCTIONS :: string.["ps_source", "ps_signal", "ps_encode", "ps_decode", "ps_phosphor", "ps_blur_h", "ps_blur_v", "ps_hline", "ps_screen"];
Crt_Pass :: enum s64 { SOURCE; SIGNAL; ENCODE; DECODE; PHOSPHOR; BLUR_H; BLUR_V; HLINE; SCREEN; }

MTL_RGBA16F : u64 : 115;
MTL_BGRA8   : u64 : 80;
MTL_RGBA8   : u64 : 70;

Crt_Target :: struct {
    tex: *void;   // id<MTLTexture>
    w, h: s64;
}

Crt :: struct {
    ready:   bool;
    device:  *void;                     // id<MTLDevice>
    pipes:   [CRT_FUNCTIONS.count] *void; // RGBA16F targets (SCREEN: BGRA8)
    screen_rgba: *void;                 // SCREEN into an RGBA8 target (the launcher's pictures)
    color:   [9] float;
    color_key: s64 = -1;
    source, comp, sig, glow_a, glow_b, hline: Crt_Target;
    lin:     [2] Crt_Target;
    cur:     s64;
    key:     u64;
    look:    s64 = -1;
    settings: u64;
    parity:  u32;
    frames:  u32;
    to_clear: [..] *void;               // new targets, cleared by the next pass list
}
crt: Crt;

make_pipeline :: (library: *void, vs: *void, name: string, format: u64) -> *void {
    ps := objc_msg(library, "newFunctionWithName:", *void, ns_string(name));
    if !ps { print("crt.metal has no %\n", name); return null; }
    defer objc_send(ps, "release");
    desc := objc_make("MTLRenderPipelineDescriptor");
    defer objc_send(desc, "release");
    objc_send(desc, "setVertexFunction:", vs);
    objc_send(desc, "setFragmentFunction:", ps);
    color := objc_msg(objc_msg(desc, "colorAttachments", *void), "objectAtIndexedSubscript:", *void, cast(u64) 0);
    objc_send(color, "setPixelFormat:", format);
    error: *void;
    p := objc_msg(crt.device, "newRenderPipelineStateWithDescriptor:error:", *void, desc, *error);
    if !p  print("The CRT's % pipeline couldn't be made: %\n", name, error_text(error));
    return p;
}

error_text :: (error: *void) -> string {
    if !error  return "(no details)";
    return from_ns_string(objc_msg(error, "localizedDescription", *void));
}

release_target :: (t: *Crt_Target) {
    if t.tex  objc_send(t.tex, "release");
    t.tex = null; t.w, t.h = 0, 0;
}

// Make t a w x h float target unless it already is; changed: new (it's
// cleared before its first use).
crt_target :: (t: *Crt_Target, w: s64, h: s64) -> ok: bool, changed: bool {
    if t.tex && t.w == w && t.h == h  return true, false;
    release_target(t);
    td := objc_msg(objc_class("MTLTextureDescriptor"), "texture2DDescriptorWithPixelFormat:width:height:mipmapped:", *void,
                   cast(u64) MTL_RGBA16F, cast(u64) w, cast(u64) h, NO_);
    objc_send(td, "setUsage:", cast(u64) (1 /* ShaderRead */ | 4 /* RenderTarget */));
    objc_send(td, "setStorageMode:", cast(u64) 2 /* Private */);
    t.tex = objc_msg(crt.device, "newTextureWithDescriptor:", *void, td);
    if !t.tex  return false, true;
    t.w, t.h = w, h;
    array_add(*crt.to_clear, t.tex);
    return true, true;
}

begin_pass :: (command_buffer: *void, target: *void, clear: bool) -> *void {
    pass := objc_msg(objc_class("MTLRenderPassDescriptor"), "renderPassDescriptor", *void);
    a := objc_msg(objc_msg(pass, "colorAttachments", *void), "objectAtIndexedSubscript:", *void, cast(u64) 0);
    objc_send(a, "setTexture:", target);
    objc_send(a, "setLoadAction:", cast(u64) ifx clear then 2 /* Clear */ else 0 /* DontCare */);
    objc_send(a, "setStoreAction:", cast(u64) 1 /* Store */);
    if clear  objc_send(a, "setClearColor:", Clear_Color.{0, 0, 0, 1});   // opaque: the launcher draws the picture over its window
    return objc_msg(command_buffer, "renderCommandEncoderWithDescriptor:", *void, pass);
}
Clear_Color :: struct { r, g, b, a: float64; }
Viewport :: struct { x, y, w, h, znear, zfar: float64; }

clear_texture :: (command_buffer: *void, tex: *void) {
    encoder := begin_pass(command_buffer, tex, true);
    objc_send(encoder, "endEncoding");
}

draw :: (encoder: *void, pipe: *void, k: *Crt_Constants, a: *void, b: *void) {
    objc_send(encoder, "setRenderPipelineState:", pipe);
    objc_send(encoder, "setFragmentBytes:length:atIndex:", cast(*void) k, cast(u64) size_of(Crt_Constants), cast(u64) 0);
    objc_send(encoder, "setFragmentTexture:atIndex:", a, cast(u64) 0);
    objc_send(encoder, "setFragmentTexture:atIndex:", ifx b then b else a, cast(u64) 1);
    objc_send(encoder, "drawPrimitives:vertexStart:vertexCount:", cast(u64) 3 /* Triangle */, cast(u64) 0, cast(u64) 3);
    objc_send(encoder, "endEncoding");
}

crt_pass :: (command_buffer: *void, pass: Crt_Pass, t: *Crt_Target, k: *Crt_Constants, a: *void, b: *void = null) {
    encoder := begin_pass(command_buffer, t.tex, false);
    draw(encoder, crt.pipes[cast(s64) pass], k, a, b);
}

#scope_export

crt_init :: (device: *void) -> bool {
    c := *crt;
    c.device = objc_msg(device, "retain", *void);
    error: *void;
    library := objc_msg(device, "newLibraryWithSource:options:error:", *void, ns_string(CRT_SOURCE), cast(*void) null, *error);
    if !library { print("crt.metal didn't compile: %\n", error_text(error)); return false; }
    defer objc_send(library, "release");
    vs := objc_msg(library, "newFunctionWithName:", *void, ns_string("vs_main"));
    defer objc_send(vs, "release");
    for CRT_FUNCTIONS {
        format: u64 = ifx it_index == cast(s64) Crt_Pass.SCREEN then MTL_BGRA8 else MTL_RGBA16F;
        c.pipes[it_index] = make_pipeline(library, vs, it, format);
        if !c.pipes[it_index]  return false;
    }
    c.screen_rgba = make_pipeline(library, vs, "ps_screen", MTL_RGBA8);
    c.ready = c.screen_rgba != null;
    return c.ready;
}

crt_ready :: () -> bool { return crt.ready; }
crt_device :: () -> *void { return crt.device; }

// Draw the picture through the CRT into `dest` (an id<MTLTexture>, BGRA8 or
// RGBA8, dest_w x dest_h), which is cleared to black first; 4:3 and
// letterboxed. The source: a w x h console picture at the top left of
// `source` (an id<MTLTexture>); key names the source frame (the signal
// passes run once per frame). The look and settings as in crt_d3d11.jai.
crt_present :: (source: *void, w: s64, h: s64, mode_w: s64, key: u64,
                look_in: *Crt_Look, look_id: s64, serial: u64, curvature: bool, kelvin: s32,
                command_buffer: *void, dest: *void, dest_w: s64, dest_h: s64, dest_rgba := false) {
    c := *crt;
    if !c.ready  return;
    look := look_in.*;
    composite := look.signal == .COMPOSITE || look.signal == .RF;
    sig_w := ifx composite then w * 4 else w;
    vw, vh := crt_picture_size(*look, dest_w, dest_h, h);
    vwi := cast(s64) vw; vhi := cast(s64) vh;
    if vwi <= 0 || vhi <= 0  return;

    all_ok := true;
    changed := false;
    fit :: (t: *Crt_Target, tw: s64, th: s64, all_ok: *bool, changed: *bool) {
        good, new := crt_target(t, tw, th);
        if !good  all_ok.* = false;
        if new  changed.* = true;
    }
    fit(*c.source, w, h, *all_ok, *changed);
    if composite  fit(*c.comp, sig_w, h, *all_ok, *changed);
    fit(*c.sig, sig_w, h, *all_ok, *changed);
    fit(*c.lin[0], sig_w, h, *all_ok, *changed);
    fit(*c.lin[1], sig_w, h, *all_ok, *changed);
    fit(*c.glow_a, w, h, *all_ok, *changed);
    fit(*c.glow_b, w, h, *all_ok, *changed);
    good := crt_target(*c.hline, vwi, h);
    if !all_ok || !good  return;
    for c.to_clear  clear_texture(command_buffer, it);
    array_reset_keeping_memory(*c.to_clear);

    run_signal := key != c.key || look_id != c.look || changed || serial != c.settings;
    if key != c.key  c.parity ^= 1;
    color_key := ((cast(s64) kelvin) << 8) | look_id;
    if color_key != c.color_key || c.settings != serial { c.color = crt_color_matrix(kelvin, look.phosphor); c.color_key = color_key; }
    k := crt_constants(*look, w, h, sig_w, mode_w, vw, vh, c.parity, c.frames, key, curvature, c.color);
    c.frames += 1;

    if run_signal {
        if look_id != c.look  for c.lin  clear_texture(command_buffer, it.tex);   // another TV: no afterglow from the last one
        crt_pass(command_buffer, .SOURCE, *c.source, *k, source);
        if composite {
            crt_pass(command_buffer, .ENCODE, *c.comp, *k, c.source.tex);
            crt_pass(command_buffer, .DECODE, *c.sig, *k, c.comp.tex);
        } else {
            crt_pass(command_buffer, .SIGNAL, *c.sig, *k, c.source.tex);
        }
        prev := c.cur;
        c.cur = 1 - c.cur;
        crt_pass(command_buffer, .PHOSPHOR, *c.lin[c.cur], *k, c.sig.tex, c.lin[prev].tex);
        crt_pass(command_buffer, .BLUR_H, *c.glow_a, *k, c.lin[c.cur].tex);
        crt_pass(command_buffer, .BLUR_V, *c.glow_b, *k, c.glow_a.tex);
        c.key = key;
        c.look = look_id;
        c.settings = serial;
    }
    crt_pass(command_buffer, .HLINE, *c.hline, *k, c.lin[c.cur].tex);
    encoder := begin_pass(command_buffer, dest, true);
    objc_send(encoder, "setViewport:", Viewport.{cast(float64) ((dest_w - vwi) / 2), cast(float64) ((dest_h - vhi) / 2), cast(float64) vwi, cast(float64) vhi, 0, 1});
    draw(encoder, ifx dest_rgba then c.screen_rgba else c.pipes[cast(s64) Crt_Pass.SCREEN], *k, c.hline.tex, c.glow_b.tex);
}

// Lets go of everything made on the device.
crt_release :: () {
    c := *crt;
    if !c.device  return;
    targets := (*Crt_Target).[*c.source, *c.comp, *c.sig, *c.glow_a, *c.glow_b, *c.hline, *c.lin[0], *c.lin[1]];
    for targets  release_target(it);
    for c.pipes  if it  objc_send(it, "release");
    if c.screen_rgba  objc_send(c.screen_rgba, "release");
    objc_send(c.device, "release");
    array_free(c.to_clear);
    c.* = .{};
}
