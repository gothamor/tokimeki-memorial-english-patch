// The CRT beam simulator on macOS: beam_d3d11.jai's procedures with Metal
// (beam.metal, beam.hlsl's twin). Two pictures at the window's size, the
// newest game frame and the one before, drawn by the presenter
// (draw_window, through the CRT); each refresh draws this refresh's band of
// them into the drawable.

beam_ready :: () -> bool { return beam.ready; }

beam_init :: (device: *void) -> bool {
    b := *beam;
    b.device = device;
    error: *void;
    library := objc_msg(device, "newLibraryWithSource:options:error:", *void, ns_string(BEAM_SOURCE), cast(*void) null, *error);
    if !library {
        print("beam.metal didn't compile: %\n", ifx error then from_ns_string(objc_msg(error, "localizedDescription", *void)) else "");
        return false;
    }
    defer objc_send(library, "release");
    vs := objc_msg(library, "newFunctionWithName:", *void, ns_string("vs_main"));
    ps := objc_msg(library, "newFunctionWithName:", *void, ns_string("ps_main"));
    defer { objc_send(vs, "release"); objc_send(ps, "release"); }
    desc := objc_make("MTLRenderPipelineDescriptor");
    defer objc_send(desc, "release");
    objc_send(desc, "setVertexFunction:", vs);
    objc_send(desc, "setFragmentFunction:", ps);
    color := objc_msg(objc_msg(desc, "colorAttachments", *void), "objectAtIndexedSubscript:", *void, cast(u64) 0);
    objc_send(color, "setPixelFormat:", cast(u64) 80 /* BGRA8Unorm */);
    b.pipeline = objc_msg(device, "newRenderPipelineStateWithDescriptor:error:", *void, desc, *error);
    b.ready = b.pipeline != null;
    return b.ready;
}

// The picture to draw the next game frame into (an id<MTLTexture>).
beam_next_target :: (w: s32, h: s32) -> *void {
    b := *beam;
    if w != b.w || h != b.h {
        for 0..1 {
            if b.tex[it]  objc_send(b.tex[it], "release");
            td := objc_msg(objc_class("MTLTextureDescriptor"), "texture2DDescriptorWithPixelFormat:width:height:mipmapped:", *void,
                           cast(u64) 80 /* BGRA8Unorm */, cast(u64) w, cast(u64) h, NO_);
            objc_send(td, "setUsage:", cast(u64) (1 /* ShaderRead */ | 4 /* RenderTarget */));
            objc_send(td, "setStorageMode:", cast(u64) 2 /* Private */);
            b.tex[it] = objc_msg(b.device, "newTextureWithDescriptor:", *void, td);
            if !b.tex[it]  { b.w, b.h = 0, 0; return null; }
        }
        b.w = w; b.h = h;
        b.frames = 0;
    }
    return b.tex[1 - b.newest];
}

beam_needs_frame :: (w: s32, h: s32) -> bool { return w != beam.w || h != beam.h || beam.frames == 0; }

beam_frame_done :: () {
    beam.newest = 1 - beam.newest;
    beam.frames += 1;
}

// This refresh's band into `target` (w x h, BGRA8), in `command_buffer`.
beam_draw :: (command_buffer: *void, target: *void, w: s32, h: s32, fph: float, raster: float, gain: float) -> bool {
    b := *beam;
    if !b.ready || b.frames < 1 || w != b.w || h != b.h  return false;
    older := ifx b.frames >= 2 then b.tex[1 - b.newest] else b.tex[b.newest];
    pass := objc_msg(objc_class("MTLRenderPassDescriptor"), "renderPassDescriptor", *void);
    a := objc_msg(objc_msg(pass, "colorAttachments", *void), "objectAtIndexedSubscript:", *void, cast(u64) 0);
    objc_send(a, "setTexture:", target);
    objc_send(a, "setLoadAction:", cast(u64) 0 /* DontCare: every pixel is drawn */);
    objc_send(a, "setStoreAction:", cast(u64) 1 /* Store */);
    encoder := objc_msg(command_buffer, "renderCommandEncoderWithDescriptor:", *void, pass);
    c := float32.[fph, raster, gain, 0];
    objc_send(encoder, "setRenderPipelineState:", b.pipeline);
    objc_send(encoder, "setFragmentBytes:length:atIndex:", cast(*void) c.data, cast(u64) 16, cast(u64) 0);
    objc_send(encoder, "setFragmentTexture:atIndex:", b.tex[b.newest], cast(u64) 0);
    objc_send(encoder, "setFragmentTexture:atIndex:", older, cast(u64) 1);
    objc_send(encoder, "drawPrimitives:vertexStart:vertexCount:", cast(u64) 3 /* Triangle */, cast(u64) 0, cast(u64) 3);
    objc_send(encoder, "endEncoding");
    return true;
}

#scope_file

beam: struct {
    ready:    bool;
    device:   *void;
    pipeline: *void;
    tex:      [2] *void;
    w, h:     s32;
    newest:   s32;
    frames:   s64;     // drawn since the size changed
};

BEAM_SOURCE :: #run,host -> string {   // embedded: compiled at startup (no Metal toolchain needed)
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/beam.metal", #filepath));
    assert(ok, "Missing beam.metal");
    return data;
};
