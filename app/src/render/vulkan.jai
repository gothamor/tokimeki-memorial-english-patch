// Vulkan render backend (Linux): the same procedures as d3d11.jai and
// metal.jai, drawing the same `Instance` quads with the same shaders.hlsl,
// compiled to SPIR-V at build time (app/build.jai). One draw, split only
// where the picture bound for images changes, as on the other systems.
//
// The instance, the device and the shared helpers are in
// platform/vulkan/vk_common.jai (also the game presenter's). Three frames in
// flight, each with its own command buffer, fence and host-visible buffer
// (the frame's constants, then its instances). Pictures are kept on the
// CPU too (premultiplied), so a device made again (a lost device, a GPU
// change) gets them back without their owners knowing.

#scope_file

VS_SPIRV :: #run,host -> string {
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../.build/gen/ui_vs.spv", #filepath));
    assert(ok, "Missing ui_vs.spv (built by app/build.jai)");
    return data;
};
PS_SPIRV :: #run,host -> string {
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../.build/gen/ui_ps.spv", #filepath));
    assert(ok, "Missing ui_ps.spv (built by app/build.jai)");
    return data;
};

Frame_Constants :: struct {
    screen_w, screen_h: float32;
    time: float32;
    pad: float32;
}

CONSTANTS_SIZE :: 256;   // the instances start after (minUniformBufferOffsetAlignment is at most 256)

vs, ps: VkShaderModule;
Pipeline_For :: struct { format: VkFormat; pipeline: VkPipeline; }
pipelines: [..] Pipeline_For;
linear_sampler, point_sampler: VkSampler;
atlas: Vk_Image;
atlas_source: struct { width, height: s64; pixels: *u8; };

swapchain: Vk_Swapchain;
back_w, back_h: s64;
wanted_w, wanted_h: s64;
device_lost: bool;
shared_mode: bool;          // drawing over another's frames (the game's Esc window): no swapchain of ours

FRAMES :: 3;
Frame :: struct {
    pool:     VkCommandPool;
    cmd:      VkCommandBuffer;
    fence:    VkFence;
    acquired: VkSemaphore;
    buffer:   Vk_Buffer;      // constants, then instances
    capacity: s64;            // instances it holds
    used:     bool;           // submitted, the fence will signal
}
frames: [FRAMES] Frame;
frame_index: s64;

// renderer_draw_over's buffers: the game's presenter submits them, with at
// most 3 frames in flight (present_vulkan.jai), so a buffer is free again
// after 4 more uses.
OVER_SLOTS :: 4;
over_buffers: [OVER_SLOTS] Vk_Buffer;
over_capacity: [OVER_SLOTS] s64;
over_index: s64;

Image_Slot :: struct {
    used:    bool;
    w, h:    s64;
    pixels:  [] u8;          // heap, premultiplied RGBA
    texture: Vk_Image;       // made on first use
    target:  bool;           // drawn on by the GPU (renderer_create_target): no pixels kept
}
images: [..] Image_Slot;

device_thread: Thread;
device_ok: bool;

#scope_export

// --- Backend interface ---

renderer_create_device :: () -> bool {
    if vk.device  return true;
    if !vk_init_instance(.NONE, "Tokimeki Memorial English Patch", windows = true)  return false;
    return vk_init_device(.{});
}

// The Vulkan driver loads on a worker thread while the window is already
// up, as Direct3D does on Windows (Mesa's and NVIDIA's take a moment).
renderer_start_device_creation :: () {
    proc :: (t: *Thread) -> s64 {
        device_ok = renderer_create_device();
        return 0;
    }
    thread_init(*device_thread, proc);
    thread_start(*device_thread);
}

renderer_device_ready :: () -> done: bool, ok: bool {
    if !thread_is_done(*device_thread, 0)  return false, false;
    return true, device_ok;
}

// `window` is window_handle: a *Linux_Window (HEADLESS draws offscreen only).
renderer_init :: (window: *void) -> bool {
    w := cast(*Linux_Window) window;
    if w.backend == .HEADLESS {
        if !vk.instance && !vk_init_instance(.NONE, "Tokimeki Memorial English Patch")  return false;
        if !vk.device && !vk_init_device(.{})  return false;
        return init_pipeline_state();
    }
    if !renderer_create_device()  return false;
    if w.backend == .X11      swapchain.surface = vk_surface_xlib(w.x_display, w.x_window);
    if w.backend == .WAYLAND  swapchain.surface = vk_surface_wayland(w.wl_display, w.wl_surface);
    if !swapchain.surface  return vk_fail("Vulkan couldn't draw into the window.");
    // The device made before the window may not present to it (a laptop
    // whose display is on the other GPU): make it again on one that does.
    supported: VkBool32;
    if vk.has_swapchain  vkGetPhysicalDeviceSurfaceSupportKHR(vk.physical, vk.queue_family, swapchain.surface, *supported);
    if !supported {
        print("Vulkan: % can't present to this window; choosing another device\n", vk.name);
        vkDestroySurfaceKHR(vk.instance, swapchain.surface, null);
        vk_destroy_device();
        if !vk_init_device(.{system = ifx w.backend == .X11 then .XLIB else .WAYLAND, display = ifx w.backend == .X11 then w.x_display else w.wl_display, visual = w.x_visual})  return false;
        if w.backend == .X11      swapchain.surface = vk_surface_xlib(w.x_display, w.x_window);
        if w.backend == .WAYLAND  swapchain.surface = vk_surface_wayland(w.wl_display, w.wl_surface);
    }
    if !init_pipeline_state()  return false;
    renderer_resize(window_w, window_h);
    return true;
}

// The launcher's UI drawn over another program's frames (the game's Esc
// window): the game's presenter made the device (vk, shared in-process).
renderer_init_shared :: () -> bool {
    if !vk.device  return false;
    shared_mode = true;
    return init_pipeline_state();
}

// Draws the instances over what's in `view` (w*h, `format`) in `cmd`,
// without clearing it. The image must be in COLOR_ATTACHMENT_OPTIMAL.
renderer_draw_over :: (view: VkImageView, format: VkFormat, cmd: VkCommandBuffer, width: s64, height: s64, instances: [] Instance, time: float) {
    if !vk.device || !view || width <= 0 || height <= 0  return;
    over_index = (over_index + 1) % OVER_SLOTS;
    buffer := *over_buffers[over_index];
    if !ensure_capacity(buffer, *over_capacity[over_index], instances.count)  return;
    vk_begin_drawing(cmd, view, width, height, clear = false);
    record_instances(cmd, buffer, format, width, height, instances, time);
    vkCmdEndRendering(cmd);
}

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
    if slot.texture.image {
        wait_idle();   // (a frame in flight may sample it)
        vk_upload(*slot.texture, x, y, w, h, slot.pixels.data + (y * slot.w + x) * 4, slot.w * 4, 4);
    }
}

renderer_free_image :: (id: s32) {
    slot := image_slot(id);
    if !slot  return;
    if slot.texture.image { wait_idle(); vk_image_destroy(*slot.texture); }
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

// What to draw a target picture into (its Vk_Image, RGBA8, left in
// SHADER_READ_ONLY between uses); null before the device is ready.
renderer_target_view :: (id: s32) -> *Vk_Image {
    slot := image_slot(id);
    if !slot || !slot.target || !image_texture(id)  return null;
    return *slot.texture;
}

// A picture's image, to be read by other GPU work.
renderer_image_view :: (id: s32) -> *Vk_Image {
    if !image_texture(id)  return null;
    return *image_slot(id).texture;
}

// The device and its queue, for other GPU work (the CRT preview).
renderer_device :: () -> VkDevice, VkQueue { return vk.device, vk.queue; }

renderer_image_size :: (id: s32) -> s64, s64 {
    slot := image_slot(id);
    if !slot  return 0, 0;
    return slot.w, slot.h;
}

renderer_upload_atlas :: (width: s64, height: s64, pixels: *u8) -> bool {
    atlas_source = .{width, height, pixels};
    if !vk.device  return true;   // uploaded when the device comes
    return upload_atlas();
}

renderer_resize :: (width: s64, height: s64) {
    if width <= 0 || height <= 0  return;
    wanted_w, wanted_h = width, height;
}

renderer_device_lost :: () -> bool { return device_lost; }
renderer_simulate_device_lost :: () { device_lost = true; }

// Everything made again on a new device (the pictures from their copies).
renderer_recover :: (window: *void) -> bool {
    if vk.device  vkDeviceWaitIdle(vk.device);
    release_device_objects();
    vk_swapchain_destroy(*swapchain);
    vk_destroy_device();
    device_lost = false;
    if !renderer_init(window)  return false;
    return true;
}

renderer_occluded :: () -> bool { return linux_window.occluded || window_minimized; }

renderer_wait_for_frame :: () {}   // the frame's fence is waited for in renderer_frame

// `vsync` false is asked while the window is being resized; FIFO is kept
// (a new swapchain for each size is made anyway).
renderer_frame :: (instances: [] Instance, clear: Color, time: float, vsync := true) {
    if !vk.device || device_lost || shared_mode  return;
    if wanted_w <= 0 || wanted_h <= 0  return;
    if linux_window.backend == .WAYLAND && !wl_frame_ready()  return;
    if !swapchain.swapchain || swapchain.out_of_date || wanted_w != back_w || wanted_h != back_h {
        if !vk_swapchain_build(*swapchain, wanted_w, wanted_h, true)  return;
        back_w, back_h = wanted_w, wanted_h;
    }
    f := next_frame();
    if !f  return;
    index := vk_swapchain_acquire(*swapchain, f.acquired, 100_000_000);
    if index < 0 {
        f.used = false;   // nothing submitted: the fence stays signalled
        return;
    }
    vkResetFences(vk.device, 1, *f.fence);
    if !ensure_capacity(*f.buffer, *f.capacity, instances.count)  return;
    cmd := f.cmd;
    vkResetCommandBuffer(cmd, 0);
    begin := VkCommandBufferBeginInfo.{flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT};
    vkBeginCommandBuffer(cmd, *begin);
    image := swapchain.images[index];
    vk_barrier(cmd, image, VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL);
    vk_begin_drawing(cmd, swapchain.views[index], swapchain.w, swapchain.h, clear = true, color = .[clear.r, clear.g, clear.b, 1]);
    record_instances(cmd, *f.buffer, swapchain.format, swapchain.w, swapchain.h, instances, time);
    vkCmdEndRendering(cmd);
    vk_barrier(cmd, image, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, VK_IMAGE_LAYOUT_PRESENT_SRC_KHR);
    vkEndCommandBuffer(cmd);

    wait_stage: VkPipelineStageFlags = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
    submit := VkSubmitInfo.{
        waitSemaphoreCount = 1, pWaitSemaphores = *f.acquired, pWaitDstStageMask = *wait_stage,
        commandBufferCount = 1, pCommandBuffers = *cmd,
        signalSemaphoreCount = 1, pSignalSemaphores = *swapchain.rendered[index],
    };
    lock(*vk.queue_lock);
    result := vkQueueSubmit(vk.queue, 1, *submit, f.fence);
    unlock(*vk.queue_lock);
    if result == VK_ERROR_DEVICE_LOST { device_lost = true; return; }
    if result != VK_SUCCESS { vk_check(result, "vkQueueSubmit"); return; }
    f.used = true;
    if linux_window.backend == .WAYLAND  wl_frame_presenting();
    vk_swapchain_present(*swapchain, index);
}

// Renders the frame offscreen and returns BGRA pixels (for --screenshot).
renderer_capture :: (width: s64, height: s64, instances: [] Instance, clear: Color, time: float) -> [] u8 {
    if !vk.device  return .[];
    target, ok := vk_image_create(width, height, VK_FORMAT_B8G8R8A8_UNORM, VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT);
    if !ok  return .[];
    defer vk_image_destroy(*target);
    buffer: Vk_Buffer;
    capacity: s64;
    if !ensure_capacity(*buffer, *capacity, instances.count)  return .[];
    defer vk_buffer_destroy(*buffer);
    cmd := vk_one_shot_begin();
    vk_transition(cmd, *target, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL);
    vk_begin_drawing(cmd, target.view, width, height, clear = true, color = .[clear.r, clear.g, clear.b, 1]);
    record_instances(cmd, *buffer, target.format, width, height, instances, time);
    vkCmdEndRendering(cmd);
    if !vk_one_shot_end(cmd)  return .[];
    return vk_read_image(*target);
}

#scope_file

init_pipeline_state :: () -> bool {
    if !vs  vs = vk_shader(VS_SPIRV);
    if !ps  ps = vk_shader(PS_SPIRV);
    if !vs || !ps  return vk_fail("The UI shaders couldn't be loaded.");
    if !linear_sampler  linear_sampler = vk_sampler(.LINEAR);
    if !point_sampler   point_sampler = vk_sampler(.POINT);
    if !linear_sampler || !point_sampler  return false;
    if !frames[0].pool {
        for * frames {
            pool_info := VkCommandPoolCreateInfo.{flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT, queueFamilyIndex = vk.queue_family};
            vkCreateCommandPool(vk.device, *pool_info, null, *it.pool);
            alloc := VkCommandBufferAllocateInfo.{commandPool = it.pool, level = VK_COMMAND_BUFFER_LEVEL_PRIMARY, commandBufferCount = 1};
            vkAllocateCommandBuffers(vk.device, *alloc, *it.cmd);
            fence_info := VkFenceCreateInfo.{flags = VK_FENCE_CREATE_SIGNALED_BIT};
            vkCreateFence(vk.device, *fence_info, null, *it.fence);
            semaphore_info := VkSemaphoreCreateInfo.{};
            vkCreateSemaphore(vk.device, *semaphore_info, null, *it.acquired);
        }
    }
    if atlas_source.pixels && !atlas.image && !upload_atlas()  return false;
    return true;
}

// The pipeline that draws into `format` targets, made on first use.
pipeline_for :: (format: VkFormat) -> VkPipeline {
    for pipelines  if it.format == format  return it.pipeline;
    attributes: [9] Vk_Attribute;
    for * attributes  it.* = .{VK_FORMAT_R32G32B32A32_SFLOAT, cast(u32) (it_index * 16)};
    #assert size_of(Instance) == 144;
    p := vk_pipeline(.{vs = vs, ps = ps, format = format, blend = .PREMULTIPLIED,
                       attributes = attributes, stride = size_of(Instance), per_instance = true});
    if p  array_add(*pipelines, .{format, p});
    return p;
}

upload_atlas :: () -> bool {
    if atlas.image  vk_image_destroy(*atlas);
    ok: bool;
    atlas, ok = vk_image_create(atlas_source.width, atlas_source.height, VK_FORMAT_R8_UNORM, VK_IMAGE_USAGE_SAMPLED_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT);
    if !ok  return false;
    return vk_upload(*atlas, 0, 0, atlas_source.width, atlas_source.height, atlas_source.pixels, atlas_source.width, 1);
}

// Room for `count` instances (after the constants) in a host buffer.
ensure_capacity :: (buffer: *Vk_Buffer, capacity: *s64, count: s64) -> bool {
    if buffer.buffer && count <= capacity.*  return true;
    if buffer.buffer  vk_buffer_destroy(buffer);
    capacity.* = max(4096, count * 2);
    ok: bool;
    buffer.*, ok = vk_buffer_create(CONSTANTS_SIZE + capacity.* * size_of(Instance), VK_BUFFER_USAGE_VERTEX_BUFFER_BIT | VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT);
    if !ok { capacity.* = 0; return false; }
    return true;
}

// The next frame's resources, once the GPU is done with them.
next_frame :: () -> *Frame {
    frame_index = (frame_index + 1) % FRAMES;
    f := *frames[frame_index];
    if f.used {
        result := vkWaitForFences(vk.device, 1, *f.fence, VK_TRUE, 2_000_000_000);
        if result == VK_ERROR_DEVICE_LOST { device_lost = true; return null; }
        f.used = false;
    }
    return f;
}

wait_idle :: () {
    if vk.device  vkDeviceWaitIdle(vk.device);
    for * frames  it.used = false;
}

// The draws of one target: constants and instances into `buffer`, then
// one draw per run of instances that share a picture.
record_instances :: (cmd: VkCommandBuffer, buffer: *Vk_Buffer, format: VkFormat, width: s64, height: s64, instances: [] Instance, time: float) {
    if !instances.count  return;
    pipeline := pipeline_for(format);
    if !pipeline  return;
    fc := cast(*Frame_Constants) buffer.mapped;
    fc.* = .{cast(float32) width, cast(float32) height, time, 0};
    memcpy(buffer.mapped + CONSTANTS_SIZE, instances.data, instances.count * size_of(Instance));
    vkCmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline);
    offset: VkDeviceSize = CONSTANTS_SIZE;
    vkCmdBindVertexBuffers(cmd, 0, 1, *buffer.buffer, *offset);

    bindings := Vk_Bindings.{
        cbuffer0 = buffer.buffer, cbuffer0_size = size_of(Frame_Constants),
        texture0 = atlas.view, sampler0 = linear_sampler, sampler1 = point_sampler,
    };
    // One draw for each run that shares a picture (instances that aren't
    // pictures join whichever run they're in). IMAGE_KIND: draw.jai.
    bound: s32 = 0;
    bindings.texture1 = atlas.view;   // (some view must be bound: the shader declares it)
    vk_push_bindings(cmd, bindings);
    start := 0;
    for inst, i: instances {
        if inst.params[3] < IMAGE_KIND - 0.5  continue;
        id := cast(s32) inst.extra[1];
        if id == bound  continue;
        if i > start  vkCmdDraw(cmd, 4, cast(u32) (i - start), 0, cast(u32) start);
        start = i;
        bound = id;
        tex := image_texture(id);
        bindings.texture1 = ifx tex then tex.view else atlas.view;
        vk_push_bindings(cmd, bindings);
    }
    vkCmdDraw(cmd, 4, cast(u32) (instances.count - start), 0, cast(u32) start);
}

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

// The picture's image, made on first use (SHADER_READ_ONLY).
image_texture :: (id: s32) -> *Vk_Image {
    slot := image_slot(id);
    if !slot || !vk.device  return null;
    if !slot.texture.image {
        ok: bool;
        if slot.target {
            slot.texture, ok = vk_image_create(slot.w, slot.h, VK_FORMAT_R8G8B8A8_UNORM,
                                               VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_SAMPLED_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT);
            if !ok  return null;
            // Black until its owner draws on it.
            cmd := vk_one_shot_begin();
            vk_transition(cmd, *slot.texture, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL);
            black: VkClearColorValue;
            black.float32_ = .[0, 0, 0, 1];
            range := VkImageSubresourceRange.{aspectMask = VK_IMAGE_ASPECT_COLOR_BIT, levelCount = 1, layerCount = 1};
            vkCmdClearColorImage(cmd, slot.texture.image, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, *black, 1, *range);
            vk_transition(cmd, *slot.texture, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
            vk_one_shot_end(cmd);
        } else {
            slot.texture, ok = vk_image_create(slot.w, slot.h, VK_FORMAT_R8G8B8A8_UNORM, VK_IMAGE_USAGE_SAMPLED_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT);
            if !ok  return null;
            vk_upload(*slot.texture, 0, 0, slot.w, slot.h, slot.pixels.data, slot.w * 4, 4);
        }
    }
    return *slot.texture;
}

// Before the device goes: everything made on it (the pictures keep their
// CPU copies; targets start black again).
release_device_objects :: () {
    if !vk.device  return;
    for * images  if it.used && it.texture.image  vk_image_destroy(*it.texture);
    vk_image_destroy(*atlas);
    for pipelines  vkDestroyPipeline(vk.device, it.pipeline, null);
    array_reset(*pipelines);
    if vs  vkDestroyShaderModule(vk.device, vs, null);
    if ps  vkDestroyShaderModule(vk.device, ps, null);
    vs, ps = 0, 0;
    if linear_sampler  vkDestroySampler(vk.device, linear_sampler, null);
    if point_sampler   vkDestroySampler(vk.device, point_sampler, null);
    linear_sampler, point_sampler = 0, 0;
    for * frames {
        vk_buffer_destroy(*it.buffer);
        if it.fence     vkDestroyFence(vk.device, it.fence, null);
        if it.acquired  vkDestroySemaphore(vk.device, it.acquired, null);
        if it.pool      vkDestroyCommandPool(vk.device, it.pool, null);
        it.* = .{};
    }
    for * over_buffers  vk_buffer_destroy(it);
    over_capacity = .[0, 0, 0, 0];
    back_w, back_h = 0, 0;
}
