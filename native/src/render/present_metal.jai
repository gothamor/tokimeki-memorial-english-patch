// The presenter on macOS (Metal): present_d3d11.jai's procedures. The game
// thread's CPU-rendered frame (the Authentic renderer, soft.jai), shown
// 4:3, letterboxed, with point sampling (present.metal).
//
// Not yet (NEXT_STEPS.md, macOS M5): the CRT display, the beam simulator and
// the Esc window; F4/F5 say so. The frame texture is managed (Intel Macs
// can't share a texture's memory with the CPU) and filled with
// replaceRegion when the game has made a new frame. nextDrawable waits for
// the display, so presenting keeps the window thread at the display's rate.

#scope_file

PRESENT_SOURCE :: #run,host -> string {   // embedded: compiled at startup (no Metal toolchain needed)
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/present.metal", #filepath));
    assert(ok, "Missing present.metal");
    return data;
};

Present_Constants :: struct { uv_scale: [2] float32; pad: [2] float32; }

MTLPixelFormatBGRA8Unorm :: 80;
MTLStorageModeManaged    :: 1;
MTLTextureUsageShaderRead :: 1;
MTLLoadActionClear   :: 2;
MTLStoreActionStore  :: 1;
MTLPrimitiveTypeTriangle :: 3;

MTLClearColor :: struct { r, g, b, a: float64; }
MTLOrigin   :: struct { x, y, z: u64; }
MTLSize     :: struct { width, height, depth: u64; }
MTLRegion   :: struct { origin: MTLOrigin; size: MTLSize; }
MTLViewport :: struct { x, y, w, h, znear, zfar: float64; }

MTLCreateSystemDefaultDevice :: () -> *void #foreign metal_lib;
CGColorSpaceCreateWithName :: (name: *void) -> *void #foreign coregraphics_lib;
CGColorSpaceRelease :: (space: *void) #foreign coregraphics_lib;

device:   *void;   // id<MTLDevice>
queue:    *void;   // id<MTLCommandQueue>
layer:    *void;   // the window's CAMetalLayer
pipeline: *void;
sampler:  *void;
texture:  *void;   // FRAME_MAX_W x FRAME_MAX_H, BGRA8
shown_serial: u64;
frame_w, frame_h: s32;
drawable_w, drawable_h: s32;
copy: [] u32;

ns_error_text :: (error: *void) -> string {
    if !error  return "(no details)";
    return from_ns_string(objc_msg(error, "localizedDescription", *void));
}

// The game's newest frame into the texture (when there's a new one: true).
upload_frame :: () -> bool {
    s := *runtime.screen;
    lock(*s.lock);
    fresh := s.latest.serial != shown_serial;
    if fresh {
        shown_serial = s.latest.serial;
        frame_w = s.latest.w; frame_h = s.latest.h;
        memcpy(copy.data, s.latest.pixels.data, FRAME_MAX_W * frame_h * 4);
    }
    unlock(*s.lock);
    if fresh && frame_w > 0 && frame_h > 0 {
        region := MTLRegion.{.{0, 0, 0}, .{cast(u64) frame_w, cast(u64) frame_h, 1}};
        objc_send(texture, "replaceRegion:mipmapLevel:withBytes:bytesPerRow:", region, cast(u64) 0, cast(*void) copy.data, cast(u64) (FRAME_MAX_W * 4));
    }
    return fresh;
}

// The frame, letterboxed 4:3, into `target` (BGRA8, w x h).
draw_window :: (command_buffer: *void, target: *void, w: s32, h: s32) {
    pass := objc_msg(objc_class("MTLRenderPassDescriptor"), "renderPassDescriptor", *void);
    a := objc_msg(objc_msg(pass, "colorAttachments", *void), "objectAtIndexedSubscript:", *void, cast(u64) 0);
    objc_send(a, "setTexture:", target);
    objc_send(a, "setLoadAction:", cast(u64) MTLLoadActionClear);
    objc_send(a, "setStoreAction:", cast(u64) MTLStoreActionStore);
    objc_send(a, "setClearColor:", MTLClearColor.{0, 0, 0, 1});
    encoder := objc_msg(command_buffer, "renderCommandEncoderWithDescriptor:", *void, pass);
    if frame_w > 0 && frame_h > 0 {
        ww := cast(float64) w; wh := cast(float64) h;
        vw := ww; vh := ww * 3 / 4;
        if vh > wh { vh = wh; vw = wh * 4 / 3; }
        objc_send(encoder, "setViewport:", MTLViewport.{(ww - vw) / 2, (wh - vh) / 2, vw, vh, 0, 1});
        c: Present_Constants;
        c.uv_scale = .[cast(float32) frame_w / FRAME_MAX_W, cast(float32) frame_h / FRAME_MAX_H];
        objc_send(encoder, "setRenderPipelineState:", pipeline);
        objc_send(encoder, "setVertexBytes:length:atIndex:", cast(*void) *c, cast(u64) size_of(Present_Constants), cast(u64) 0);
        objc_send(encoder, "setFragmentTexture:atIndex:", texture, cast(u64) 0);
        objc_send(encoder, "setFragmentSamplerState:atIndex:", sampler, cast(u64) 0);
        objc_send(encoder, "drawPrimitives:vertexStart:vertexCount:", cast(u64) MTLPrimitiveTypeTriangle, cast(u64) 0, cast(u64) 3);
    }
    objc_send(encoder, "endEncoding");
}

#scope_export

present_init :: (window: *void) -> bool {
    pool := objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    device = MTLCreateSystemDefaultDevice();
    if !device { print("No Metal device\n"); return false; }
    queue = objc_msg(device, "newCommandQueue", *void);
    view := objc_msg(window, "contentView", *void);
    if !queue || !view  return false;

    layer = objc_msg(objc_class("CAMetalLayer"), "layer", *void);
    objc_msg(layer, "retain", *void);
    objc_send(layer, "setDevice:", device);
    objc_send(layer, "setPixelFormat:", cast(u64) MTLPixelFormatBGRA8Unorm);
    objc_send(layer, "setFramebufferOnly:", YES_);
    objc_send(layer, "setMaximumDrawableCount:", cast(u64) 2);   // one frame queued at most, as on Windows
    objc_send(layer, "setOpaque:", YES_);
    // The frame's pixels are sRGB values: so macOS's colour management
    // leaves them as they are.
    space := CGColorSpaceCreateWithName(ns_string("kCGColorSpaceSRGB"));
    if space { objc_send(layer, "setColorspace:", space); CGColorSpaceRelease(space); }
    objc_send(view, "setLayer:", layer);   // a layer-hosting view: setLayer before setWantsLayer
    objc_send(view, "setWantsLayer:", YES_);
    objc_send(layer, "setContentsScale:", objc_msg(window, "backingScaleFactor", float64));

    error: *void;
    library := objc_msg(device, "newLibraryWithSource:options:error:", *void, ns_string(PRESENT_SOURCE), cast(*void) null, *error);
    if !library { print("The presenter's shaders didn't compile: %\n", ns_error_text(error)); return false; }
    defer objc_send(library, "release");
    vs := objc_msg(library, "newFunctionWithName:", *void, ns_string("vs_main"));
    ps := objc_msg(library, "newFunctionWithName:", *void, ns_string("ps_main"));
    defer { objc_send(vs, "release"); objc_send(ps, "release"); }
    desc := objc_make("MTLRenderPipelineDescriptor");
    defer objc_send(desc, "release");
    objc_send(desc, "setVertexFunction:", vs);
    objc_send(desc, "setFragmentFunction:", ps);
    color := objc_msg(objc_msg(desc, "colorAttachments", *void), "objectAtIndexedSubscript:", *void, cast(u64) 0);
    objc_send(color, "setPixelFormat:", cast(u64) MTLPixelFormatBGRA8Unorm);
    pipeline = objc_msg(device, "newRenderPipelineStateWithDescriptor:error:", *void, desc, *error);
    if !pipeline { print("The presenter's pipeline couldn't be made: %\n", ns_error_text(error)); return false; }

    sd := objc_make("MTLSamplerDescriptor");   // nearest, clamped: the defaults
    sampler = objc_msg(device, "newSamplerStateWithDescriptor:", *void, sd);
    objc_send(sd, "release");

    td := objc_msg(objc_class("MTLTextureDescriptor"), "texture2DDescriptorWithPixelFormat:width:height:mipmapped:", *void,
                   cast(u64) MTLPixelFormatBGRA8Unorm, cast(u64) FRAME_MAX_W, cast(u64) FRAME_MAX_H, NO_);
    objc_send(td, "setUsage:", cast(u64) MTLTextureUsageShaderRead);
    objc_send(td, "setStorageMode:", cast(u64) MTLStorageModeManaged);
    texture = objc_msg(device, "newTextureWithDescriptor:", *void, td);
    if !sampler || !texture  return false;
    copy = NewArray(FRAME_MAX_W * FRAME_MAX_H, u32);
    game_window.resized = true;
    // No pacing_start: the game keeps the console's clock (following the
    // display with CVDisplayLink comes later).
    return true;
}

// Draw the latest frame. (fph and raster are the beam simulator's, which
// isn't ported yet.)
present_frame :: (fph: float = 0, raster: float = 0) {
    if !layer  return;
    pool := objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    w, h := game_window.width, game_window.height;
    if w <= 0 || h <= 0  return;
    if game_window.resized || w != drawable_w || h != drawable_h {
        game_window.resized = false;
        objc_send(layer, "setDrawableSize:", NSSize.{cast(float64) w, cast(float64) h});
        drawable_w, drawable_h = w, h;
    }
    upload_frame();
    drawable := objc_msg(layer, "nextDrawable", *void);
    if !drawable  return;
    command_buffer := objc_msg(queue, "commandBuffer", *void);
    draw_window(command_buffer, objc_msg(drawable, "texture", *void), w, h);
    objc_send(command_buffer, "presentDrawable:", drawable);
    objc_send(command_buffer, "commit");
}

// The window's picture as it's shown, drawn again offscreen and saved as a
// PNG (F10 with TOKI_WINDOW_SHOTS=1).
save_window_picture :: (path: string) -> bool {
    w := game_window.width; h := game_window.height;
    if !device || w <= 0 || h <= 0  return false;
    pool := objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    td := objc_msg(objc_class("MTLTextureDescriptor"), "texture2DDescriptorWithPixelFormat:width:height:mipmapped:", *void,
                   cast(u64) MTLPixelFormatBGRA8Unorm, cast(u64) w, cast(u64) h, NO_);
    objc_send(td, "setUsage:", cast(u64) 4 /* RenderTarget */);
    objc_send(td, "setStorageMode:", cast(u64) MTLStorageModeManaged);
    target := objc_msg(device, "newTextureWithDescriptor:", *void, td);
    if !target  return false;
    defer objc_send(target, "release");
    upload_frame();
    command_buffer := objc_msg(queue, "commandBuffer", *void);
    draw_window(command_buffer, target, w, h);
    blit := objc_msg(command_buffer, "blitCommandEncoder", *void);
    objc_send(blit, "synchronizeResource:", target);
    objc_send(blit, "endEncoding");
    objc_send(command_buffer, "commit");
    objc_send(command_buffer, "waitUntilCompleted");
    bgra := NewArray(w * h * 4, u8,, temp);
    region := MTLRegion.{.{0, 0, 0}, .{cast(u64) w, cast(u64) h, 1}};
    objc_send(target, "getBytes:bytesPerRow:fromRegion:mipmapLevel:", cast(*void) bgra.data, cast(u64) (w * 4), region, cast(u64) 0);
    for i: 0..w * h - 1  bgra[i * 4 + 3] = 255;
    return write_png_bgra(path, w, h, bgra);
}

// The function keys: the CRT display isn't on macOS yet.
present_next_crt :: () { game_notify("TV", "The CRT display isn't on macOS yet"); }
present_toggle_curvature :: () { present_next_crt(); }
present_next_white :: () { present_next_crt(); }

save_beam_pictures :: (dir: string, fph: float) -> s64 { return 0; }
