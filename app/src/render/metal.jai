// Metal render backend (macOS): the same procedures as d3d11.jai, drawing
// the same `Instance` quads with shaders.metal (the twin of shaders.hlsl),
// compiled from source by the system when the app starts. One draw, split
// only where the picture bound for images changes, as on Direct3D.
//
// Textures are MANAGED (a copy in RAM and one on the GPU): Intel Macs can't
// share a texture's memory with the CPU, and on Apple Silicon managed works
// as shared. Reading a frame back (renderer_capture) synchronizes it with a
// blit first. Instances go into one of three shared buffers in turn; one is
// reused only when the frame that used it has finished.

#scope_file

SHADER_SOURCE :: #run,host -> string {   // embedded: compiled at startup (no Metal toolchain needed)
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/shaders.metal", #filepath));
    assert(ok, "Missing shaders.metal");
    return data;
};

Frame_Constants :: struct {
    screen_w, screen_h: float32;
    time: float32;
    pad: float32;
}

MTLPixelFormatR8Unorm     :: 10;
MTLPixelFormatRGBA8Unorm  :: 70;
MTLPixelFormatBGRA8Unorm  :: 80;
MTLStorageModeShared      :: 0;
MTLStorageModeManaged     :: 1;
MTLStorageModePrivate     :: 2;
MTLResourceStorageModeShared :: 0;
MTLTextureUsageShaderRead   :: 1;
MTLTextureUsageRenderTarget :: 4;
MTLPrimitiveTypeTriangleStrip :: 4;
MTLLoadActionLoad  :: 1;
MTLLoadActionClear :: 2;
MTLStoreActionStore :: 1;
MTLBlendFactorOne :: 1;
MTLBlendFactorOneMinusSourceAlpha :: 5;
MTLSamplerMinMagFilterNearest :: 0;
MTLSamplerMinMagFilterLinear  :: 1;
MTLSamplerAddressModeClampToEdge :: 0;
MTLCommandBufferStatusCompleted :: 4;

MTLClearColor :: struct { r, g, b, a: float64; }
MTLOrigin :: struct { x, y, z: u64; }
MTLSize   :: struct { width, height, depth: u64; }
MTLRegion :: struct { origin: MTLOrigin; size: MTLSize; }
MTLViewport :: struct { x, y, w, h, znear, zfar: float64; }
MTLScissorRect :: struct { x, y, width, height: u64; }

MTLCreateSystemDefaultDevice :: () -> *void #foreign metal_lib;
CGColorSpaceCreateWithName :: (name: *void) -> *void #foreign coregraphics_lib;
CGColorSpaceRelease :: (space: *void) #foreign coregraphics_lib;

device:         *void;     // id<MTLDevice>
queue:          *void;     // id<MTLCommandQueue>
layer:          *void;     // the window's CAMetalLayer (null when drawing over another's frames)
pipeline:       *void;     // id<MTLRenderPipelineState>, BGRA8 targets
pipeline_rgba:  *void;     // the same for RGBA8 targets (pictures drawn on by the GPU)
linear_sampler: *void;
point_sampler:  *void;
atlas:          *void;     // id<MTLTexture>, R8
back_w, back_h: s64;
occluded:       bool;
device_lost:    bool;      // Metal reports no device loss for the default device: never set but by the test

FRAME_SLOTS :: 3;
Frame_Slot :: struct {
    buffer:   *void;       // id<MTLBuffer>, shared
    capacity: s64;         // instances it holds
    last:     *void;       // the command buffer that last used it (retained), or null
}
slots: [FRAME_SLOTS] Frame_Slot;
slot_index: s64;

// Pictures: kept on the CPU too (premultiplied), so a device made later gets them back.
Image_Slot :: struct {
    used:    bool;
    w, h:    s64;
    pixels:  [] u8;          // heap, premultiplied RGBA
    texture: *void;          // id<MTLTexture>, made on first use
    target:  bool;           // drawn on by the GPU (renderer_create_target): no pixels kept
}
images: [..] Image_Slot;

atlas_source: struct { width, height: s64; pixels: *u8; };

#scope_export

// --- Backend interface ---

renderer_create_device :: () -> bool {
    if device  return true;
    device = MTLCreateSystemDefaultDevice();
    if !device { log_error("No Metal device: this Mac can't draw the app."); return false; }
    queue = objc_msg(device, "newCommandQueue", *void);
    return queue != null;
}

#scope_file
device_thread: Thread;
device_ok: bool;
#scope_export

// Getting the device is quick on macOS, but it's done the same way as on
// Windows (a worker thread while the window is already up).
renderer_start_device_creation :: () {
    proc :: (t: *Thread) -> s64 {
        pool := objc_autoreleasePoolPush();
        device_ok = renderer_create_device();
        objc_autoreleasePoolPop(pool);
        return 0;
    }
    thread_init(*device_thread, proc);
    thread_start(*device_thread);
}

renderer_device_ready :: () -> done: bool, ok: bool {
    if !thread_is_done(*device_thread, 0)  return false, false;
    return true, device_ok;
}

// `window` is the NSWindow (window_handle): its content view gets a
// CAMetalLayer that this draws into.
renderer_init :: (window: *void) -> bool {
    if !device && !renderer_create_device()  return false;
    view := objc_msg(window, "contentView", *void);
    if !view  return false;

    layer = objc_msg(objc_class("CAMetalLayer"), "layer", *void);
    objc_msg(layer, "retain", *void);
    objc_send(layer, "setDevice:", device);
    objc_send(layer, "setPixelFormat:", cast(u64) MTLPixelFormatBGRA8Unorm);
    objc_send(layer, "setFramebufferOnly:", YES_);
    objc_send(layer, "setMaximumDrawableCount:", cast(u64) 2);   // the lowest latency: nextDrawable waits for the display
    objc_send(layer, "setOpaque:", YES_);
    // The shaders write sRGB values (as Windows shows a BGRA8 swap chain):
    // tell macOS, so its colour management leaves them as they are.
    space := CGColorSpaceCreateWithName(ns_string("kCGColorSpaceSRGB"));
    if space { objc_send(layer, "setColorspace:", space); CGColorSpaceRelease(space); }
    // A layer-hosting view: setLayer before setWantsLayer.
    objc_send(view, "setLayer:", layer);
    objc_send(view, "setWantsLayer:", YES_);
    objc_send(layer, "setContentsScale:", objc_msg(window, "backingScaleFactor", float64));

    if !init_pipeline()  return false;
    renderer_resize(window_w, window_h);
    return true;
}

// The launcher's UI drawn over another program's frames (the game's Esc
// window). `shared_device` is the presenter's MTLDevice, `shared_queue` its
// command queue.
renderer_init_shared :: (shared_device: *void, shared_queue: *void) -> bool {
    device = objc_msg(shared_device, "retain", *void);
    queue = objc_msg(shared_queue, "retain", *void);
    return init_pipeline();
}

// Draws the instances over what's in `target` (an id<MTLTexture>, BGRA8) in
// `command_buffer`, without clearing it.
renderer_draw_over :: (target: *void, command_buffer: *void, width: s64, height: s64, instances: [] Instance, time: float) {
    if !device || !target || width <= 0 || height <= 0  return;
    draw_instances(command_buffer, target, width, height, instances, .{}, time, clear_target = false);
}

#scope_file
init_pipeline :: () -> bool {
    error: *void;
    library := objc_msg(device, "newLibraryWithSource:options:error:", *void, ns_string(SHADER_SOURCE), cast(*void) null, *error);
    if !library {
        log_error("The UI shaders didn't compile: %", ns_error_text(error));
        return false;
    }
    defer objc_send(library, "release");
    vs := objc_msg(library, "newFunctionWithName:", *void, ns_string("vs_main"));
    ps := objc_msg(library, "newFunctionWithName:", *void, ns_string("ps_main"));
    defer { objc_send(vs, "release"); objc_send(ps, "release"); }

    make :: (format: u64) -> *void #expand {
        desc := objc_make("MTLRenderPipelineDescriptor");
        defer objc_send(desc, "release");
        objc_send(desc, "setVertexFunction:", vs);
        objc_send(desc, "setFragmentFunction:", ps);
        attachments := objc_msg(desc, "colorAttachments", *void);
        color := objc_msg(attachments, "objectAtIndexedSubscript:", *void, cast(u64) 0);
        objc_send(color, "setPixelFormat:", format);
        // Premultiplied alpha.
        objc_send(color, "setBlendingEnabled:", YES_);
        objc_send(color, "setSourceRGBBlendFactor:", cast(u64) MTLBlendFactorOne);
        objc_send(color, "setDestinationRGBBlendFactor:", cast(u64) MTLBlendFactorOneMinusSourceAlpha);
        objc_send(color, "setSourceAlphaBlendFactor:", cast(u64) MTLBlendFactorOne);
        objc_send(color, "setDestinationAlphaBlendFactor:", cast(u64) MTLBlendFactorOneMinusSourceAlpha);
        err: *void;
        p := objc_msg(device, "newRenderPipelineStateWithDescriptor:error:", *void, desc, *err);
        if !p  log_error("The UI pipeline couldn't be made: %", ns_error_text(err));
        return p;
    }
    if !pipeline       pipeline = make(MTLPixelFormatBGRA8Unorm);
    if !pipeline_rgba  pipeline_rgba = make(MTLPixelFormatRGBA8Unorm);
    if !pipeline || !pipeline_rgba  return false;

    sampler :: (filter: u64) -> *void #expand {
        desc := objc_make("MTLSamplerDescriptor");
        defer objc_send(desc, "release");
        objc_send(desc, "setMinFilter:", filter);
        objc_send(desc, "setMagFilter:", filter);
        objc_send(desc, "setSAddressMode:", cast(u64) MTLSamplerAddressModeClampToEdge);
        objc_send(desc, "setTAddressMode:", cast(u64) MTLSamplerAddressModeClampToEdge);
        return objc_msg(device, "newSamplerStateWithDescriptor:", *void, desc);
    }
    if !linear_sampler  linear_sampler = sampler(MTLSamplerMinMagFilterLinear);
    if !point_sampler   point_sampler = sampler(MTLSamplerMinMagFilterNearest);
    return linear_sampler && point_sampler;
}

ns_error_text :: (error: *void) -> string {
    if !error  return "(no details)";
    return from_ns_string(objc_msg(error, "localizedDescription", *void));
}

// A texture of `format`, managed (or private when only the GPU uses it).
make_texture :: (w: s64, h: s64, format: u64, usage: u64, storage: u64) -> *void {
    desc := objc_msg(objc_class("MTLTextureDescriptor"), "texture2DDescriptorWithPixelFormat:width:height:mipmapped:", *void,
                     format, cast(u64) w, cast(u64) h, NO_);
    objc_send(desc, "setUsage:", usage);
    objc_send(desc, "setStorageMode:", storage);
    return objc_msg(device, "newTextureWithDescriptor:", *void, desc);
}

upload :: (texture: *void, x: s64, y: s64, w: s64, h: s64, pixels: *void, pitch: s64) {
    region := MTLRegion.{.{cast(u64) x, cast(u64) y, 0}, .{cast(u64) w, cast(u64) h, 1}};
    objc_send(texture, "replaceRegion:mipmapLevel:withBytes:bytesPerRow:", region, cast(u64) 0, pixels, cast(u64) pitch);
}
#scope_export

// A picture for draw_image: `rgba` is w*h straight-alpha RGBA, copied.
// Returns its id (> 0), or 0 for an empty picture.
renderer_create_image :: (w: s64, h: s64, rgba: *u8) -> s32 {
    if w <= 0 || h <= 0  return 0;
    slot, id := new_image_slot();
    slot.* = .{used = true, w = w, h = h};
    slot.pixels = NewArray(w * h * 4, u8);
    premultiply_into(slot.pixels.data, rgba, w * h);
    return id;
}

// Replaces a w*h region at (x, y) of a picture (rows `pitch` bytes apart).
renderer_update_image :: (id: s32, x: s64, y: s64, w: s64, h: s64, rgba: *u8, pitch: s64) {
    slot := image_slot(id);
    if !slot || slot.target || x < 0 || y < 0 || w <= 0 || h <= 0 || x + w > slot.w || y + h > slot.h  return;
    for row: 0..h - 1  premultiply_into(slot.pixels.data + ((y + row) * slot.w + x) * 4, rgba + row * pitch, w);
    if slot.texture  upload(slot.texture, x, y, w, h, slot.pixels.data + (y * slot.w + x) * 4, slot.w * 4);
}

renderer_free_image :: (id: s32) {
    slot := image_slot(id);
    if !slot  return;
    if slot.texture  objc_send(slot.texture, "release");
    array_free(slot.pixels);
    slot.* = .{};
}

// A picture the GPU draws on (the CRT preview): w*h, opaque, drawn with
// draw_image like any other.
renderer_create_target :: (w: s64, h: s64) -> s32 {
    if w <= 0 || h <= 0  return 0;
    slot, id := new_image_slot();
    slot.* = .{used = true, w = w, h = h, target = true};
    return id;
}

// What to draw a target picture into (its id<MTLTexture>, RGBA8); null
// before the device is ready.
renderer_target_view :: (id: s32) -> *void {
    slot := image_slot(id);
    if !slot || !slot.target  return null;
    return image_texture(id);
}

// A picture's texture, to be read by other GPU work.
renderer_image_view :: (id: s32) -> *void { return image_texture(id); }

// The device and its command queue, for other GPU work (the CRT preview).
renderer_device :: () -> *void, *void { return device, queue; }

renderer_image_size :: (id: s32) -> s64, s64 {
    slot := image_slot(id);
    if !slot  return 0, 0;
    return slot.w, slot.h;
}

renderer_upload_atlas :: (width: s64, height: s64, pixels: *u8) -> bool {
    atlas_source = .{width, height, pixels};
    if atlas  objc_send(atlas, "release");
    atlas = make_texture(width, height, MTLPixelFormatR8Unorm, MTLTextureUsageShaderRead, MTLStorageModeManaged);
    if !atlas  return false;
    upload(atlas, 0, 0, width, height, pixels, width);
    return true;
}

renderer_resize :: (width: s64, height: s64) {
    if !layer || width <= 0 || height <= 0  return;
    if width == back_w && height == back_h  return;
    objc_send(layer, "setDrawableSize:", NSSize.{cast(float64) width, cast(float64) height});
    back_w = width;
    back_h = height;
}

// Metal has no device loss for the built-in GPU; an eGPU unplugged is
// reported as a failed command buffer, which isn't handled yet.
renderer_device_lost :: () -> bool { return device_lost; }
renderer_simulate_device_lost :: () { device_lost = true; }
renderer_recover :: (window: *void) -> bool { device_lost = false; return true; }

renderer_occluded :: () -> bool { return occluded; }

// nextDrawable (in renderer_frame) waits for the display already.
renderer_wait_for_frame :: () {}

// `vsync` false presents at once (used while the window is being resized:
// the frame is then shown with the window's new size, in the same
// transaction).
renderer_frame :: (instances: [] Instance, clear: Color, time: float, vsync := true) {
    if !layer || back_w <= 0 || back_h <= 0  return;
    pool := objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    occluded = (objc_msg(window_handle, "occlusionState", u64) & 2 /* visible */) == 0;
    objc_send(layer, "setPresentsWithTransaction:", ifx vsync then NO_ else YES_);
    drawable := objc_msg(layer, "nextDrawable", *void);
    if !drawable  return;
    target := objc_msg(drawable, "texture", *void);
    command_buffer := objc_msg(queue, "commandBuffer", *void);
    draw_instances(command_buffer, target, back_w, back_h, instances, clear, time);
    if vsync {
        objc_send(command_buffer, "presentDrawable:", drawable);
        objc_send(command_buffer, "commit");
    } else {
        objc_send(command_buffer, "commit");
        objc_send(command_buffer, "waitUntilScheduled");
        objc_send(drawable, "present");
    }
}

// Renders the frame offscreen and returns BGRA pixels (for --screenshot).
renderer_capture :: (width: s64, height: s64, instances: [] Instance, clear: Color, time: float) -> [] u8 {
    pool := objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    target := make_texture(width, height, MTLPixelFormatBGRA8Unorm, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModeManaged);
    if !target  return .[];
    defer objc_send(target, "release");
    command_buffer := objc_msg(queue, "commandBuffer", *void);
    draw_instances(command_buffer, target, width, height, instances, clear, time);
    blit := objc_msg(command_buffer, "blitCommandEncoder", *void);
    objc_send(blit, "synchronizeResource:", target);
    objc_send(blit, "endEncoding");
    objc_send(command_buffer, "commit");
    objc_send(command_buffer, "waitUntilCompleted");
    pixels := NewArray(width * height * 4, u8);
    region := MTLRegion.{.{0, 0, 0}, .{cast(u64) width, cast(u64) height, 1}};
    objc_send(target, "getBytes:bytesPerRow:fromRegion:mipmapLevel:", pixels.data, cast(u64) (width * 4), region, cast(u64) 0);
    return pixels;
}

#scope_file

new_image_slot :: () -> *Image_Slot, s32 {
    for * images  if !it.used  return it, cast(s32) it_index + 1;
    slot := array_add(*images);
    return slot, cast(s32) images.count;
}

image_slot :: (id: s32) -> *Image_Slot {
    if id <= 0 || id > images.count || !images[id - 1].used  return null;
    return *images[id - 1];
}

premultiply_into :: (dest: *u8, src: *u8, count: s64) {
    for i: 0..count - 1 {
        s := src + i * 4;
        d := dest + i * 4;
        a := cast(u32) s[3];
        d[0] = cast(u8) ((s[0] * a + 127) / 255);
        d[1] = cast(u8) ((s[1] * a + 127) / 255);
        d[2] = cast(u8) ((s[2] * a + 127) / 255);
        d[3] = s[3];
    }
}

// The picture's texture, made on first use.
image_texture :: (id: s32) -> *void {
    slot := image_slot(id);
    if !slot || !device  return null;
    if !slot.texture {
        if slot.target {
            slot.texture = make_texture(slot.w, slot.h, MTLPixelFormatRGBA8Unorm, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
            if slot.texture {
                // Black until its owner draws on it.
                command_buffer := objc_msg(queue, "commandBuffer", *void);
                pass := render_pass(slot.texture, true, .{0, 0, 0, 1});
                encoder := objc_msg(command_buffer, "renderCommandEncoderWithDescriptor:", *void, pass);
                objc_send(encoder, "endEncoding");
                objc_send(command_buffer, "commit");
            }
        } else {
            slot.texture = make_texture(slot.w, slot.h, MTLPixelFormatRGBA8Unorm, MTLTextureUsageShaderRead, MTLStorageModeManaged);
            if slot.texture  upload(slot.texture, 0, 0, slot.w, slot.h, slot.pixels.data, slot.w * 4);
        }
    }
    return slot.texture;
}

render_pass :: (target: *void, clear: bool, color: Color) -> *void {
    pass := objc_msg(objc_class("MTLRenderPassDescriptor"), "renderPassDescriptor", *void);
    attachments := objc_msg(pass, "colorAttachments", *void);
    a := objc_msg(attachments, "objectAtIndexedSubscript:", *void, cast(u64) 0);
    objc_send(a, "setTexture:", target);
    objc_send(a, "setLoadAction:", cast(u64) ifx clear then MTLLoadActionClear else MTLLoadActionLoad);
    objc_send(a, "setStoreAction:", cast(u64) MTLStoreActionStore);
    if clear  objc_send(a, "setClearColor:", MTLClearColor.{color.r, color.g, color.b, 1});
    return pass;
}

// The next instance buffer, big enough for `count` instances, once the GPU
// is done with it.
next_slot :: (count: s64) -> *Frame_Slot {
    slot_index = (slot_index + 1) % FRAME_SLOTS;
    s := *slots[slot_index];
    if s.last {
        if objc_msg(s.last, "status", u64) < MTLCommandBufferStatusCompleted  objc_send(s.last, "waitUntilCompleted");
        objc_send(s.last, "release");
        s.last = null;
    }
    if count > s.capacity {
        if s.buffer  objc_send(s.buffer, "release");
        s.capacity = max(4096, count * 2);
        s.buffer = objc_msg(device, "newBufferWithLength:options:", *void, cast(u64) (s.capacity * size_of(Instance)), cast(u64) MTLResourceStorageModeShared);
        if !s.buffer { s.capacity = 0; return null; }
    }
    return s;
}

draw_instances :: (command_buffer: *void, target: *void, width: s64, height: s64, instances: [] Instance, clear: Color, time: float, clear_target := true) {
    pass := render_pass(target, clear_target, clear);
    encoder := objc_msg(command_buffer, "renderCommandEncoderWithDescriptor:", *void, pass);
    if !encoder  return;
    defer objc_send(encoder, "endEncoding");
    if !instances.count  return;

    slot := next_slot(instances.count);
    if !slot  return;
    memcpy(objc_msg(slot.buffer, "contents", *void), instances.data, instances.count * size_of(Instance));
    slot.last = objc_msg(command_buffer, "retain", *void);

    rgba := objc_msg(target, "pixelFormat", u64) == MTLPixelFormatRGBA8Unorm;
    objc_send(encoder, "setRenderPipelineState:", ifx rgba then pipeline_rgba else pipeline);
    fc := Frame_Constants.{cast(float32) width, cast(float32) height, time, 0};
    objc_send(encoder, "setVertexBuffer:offset:atIndex:", slot.buffer, cast(u64) 0, cast(u64) 0);
    objc_send(encoder, "setVertexBytes:length:atIndex:", *fc, cast(u64) size_of(Frame_Constants), cast(u64) 1);
    objc_send(encoder, "setFragmentBytes:length:atIndex:", *fc, cast(u64) size_of(Frame_Constants), cast(u64) 1);
    objc_send(encoder, "setFragmentTexture:atIndex:", atlas, cast(u64) 0);
    objc_send(encoder, "setFragmentSamplerState:atIndex:", linear_sampler, cast(u64) 0);
    objc_send(encoder, "setFragmentSamplerState:atIndex:", point_sampler, cast(u64) 1);

    // One draw for each run that shares a picture (instances that aren't
    // pictures join whichever run they're in). IMAGE_KIND: draw.jai.
    draw :: (first: s64, count: s64) #expand {
        objc_send(encoder, "drawPrimitives:vertexStart:vertexCount:instanceCount:baseInstance:",
                  cast(u64) MTLPrimitiveTypeTriangleStrip, cast(u64) 0, cast(u64) 4, cast(u64) count, cast(u64) first);
    }
    bound: s32 = 0;
    start := 0;
    for inst, i: instances {
        if inst.params[3] < IMAGE_KIND - 0.5  continue;
        id := cast(s32) inst.extra[1];
        if id == bound  continue;
        if i > start  draw(start, i - start);
        start = i;
        bound = id;
        objc_send(encoder, "setFragmentTexture:atIndex:", image_texture(id), cast(u64) 1);
    }
    draw(start, instances.count - start);
}
