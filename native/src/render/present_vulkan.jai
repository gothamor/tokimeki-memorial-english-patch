// The presenter on Linux (Vulkan): present_d3d11.jai's procedures. The game
// thread's CPU-rendered frame (the Authentic renderer, soft.jai), shown 4:3,
// letterboxed, with point sampling (present.hlsl, compiled to SPIR-V), then
// the overlay (overlay_vulkan.jai) over it. The frame goes up through a
// staging buffer of its frame-in-flight when the game has made a new one.
//
// Vulkan is shared with vk_common.jai (the launcher's renderer uses the same
// helpers; in play mode the launcher's Esc window draws with this device).
// The swapchain is FIFO. On Wayland a present waits for the compositor's
// frame callback first (game_wayland.jai), so a hidden window never blocks
// it. With a TV chosen the frame goes through the CRT display
// (crt_vulkan.jai), and on a display of 100 Hz or more the beam simulator
// (beam_vulkan.jai) can draw it a band per refresh.

present_init :: (window: *void) -> bool {
    target: Vk_Present_Target;
    system: Vk_Window_System;
    if game_window.backend == .WAYLAND {
        system = .WAYLAND;
        target = .{system = .WAYLAND, display = game_window.wl_display};
    } else {
        system = .XLIB;
        target = .{system = .XLIB, display = game_window.x_display, visual = game_window.x_visual};
    }
    if !vk_init_instance(system, "Tokimeki Memorial") { print("%\n", vk_error()); return false; }
    if system == .WAYLAND  swapchain.surface = vk_surface_wayland(game_window.wl_display, game_window.wl_surface);
    else                   swapchain.surface = vk_surface_xlib(game_window.x_display, game_window.x_window);
    if !swapchain.surface { print("Couldn't make the Vulkan surface: %\n", vk_error()); return false; }
    if !vk_init_device(target) { print("%\n", vk_error()); return false; }

    vs = vk_shader(PRESENT_VS_SPIRV);
    ps = vk_shader(PRESENT_PS_SPIRV);
    if !vs || !ps { print("The presenter's shaders couldn't be loaded\n"); return false; }
    sampler = vk_sampler(.POINT);
    ok: bool;
    texture, ok = vk_image_create(FRAME_MAX_W, FRAME_MAX_H, VK_FORMAT_B8G8R8A8_UNORM, VK_IMAGE_USAGE_SAMPLED_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT);
    if !sampler || !ok  return false;
    // Black until the first frame.
    black := NewArray(FRAME_MAX_W * FRAME_MAX_H * 4, u8,, temp);
    if !vk_upload(*texture, 0, 0, FRAME_MAX_W, FRAME_MAX_H, black.data, FRAME_MAX_W * 4, 4)  return false;
    for * frames {
        pool_info := VkCommandPoolCreateInfo.{flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT, queueFamilyIndex = vk.queue_family};
        if !vk_check(vkCreateCommandPool(vk.device, *pool_info, null, *it.pool), "vkCreateCommandPool")  return false;
        alloc := VkCommandBufferAllocateInfo.{commandPool = it.pool, level = VK_COMMAND_BUFFER_LEVEL_PRIMARY, commandBufferCount = 1};
        vkAllocateCommandBuffers(vk.device, *alloc, *it.cmd);
        fence_info := VkFenceCreateInfo.{flags = VK_FENCE_CREATE_SIGNALED_BIT};
        vkCreateFence(vk.device, *fence_info, null, *it.fence);
        semaphore_info := VkSemaphoreCreateInfo.{};
        vkCreateSemaphore(vk.device, *semaphore_info, null, *it.acquired);
        it.staging, ok = vk_buffer_create(CONSTANTS + FRAME_MAX_W * FRAME_MAX_H * 4, VK_BUFFER_USAGE_TRANSFER_SRC_BIT | VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT);
        if !ok  return false;
    }
    if !overlay_init()  print("The settings page is unavailable.\n");
    if !crt_init()  print("The CRT display is unavailable.\n");
    if !beam_init()  print("The CRT beam simulator is unavailable.\n");
    game_window.resized = true;
    pacing_start(display_output_for_window());
    return true;
}

// Draw the latest frame. (fph, raster: the beam simulator's, with
// beam_vulkan.jai.)
present_frame :: (fph: float = 0, raster: float = 0) {
    // --hidden: never shown (a present would map a Wayland window). The
    // window pictures are drawn offscreen (save_window_picture).
    if !vk.device || !swapchain.surface || runtime.screen.hidden  return;
    w, h := game_window.width, game_window.height;
    if w <= 0 || h <= 0  return;
    if game_window.backend == .WAYLAND && !gwl_can_present()  return;
    if game_window.resized || swapchain.out_of_date || !swapchain.swapchain || swapchain.w != w || swapchain.h != h {
        game_window.resized = false;
        if !vk_swapchain_build(*swapchain, w, h, vsync = true)  return;
    }
    display_output_check();
    f := next_frame();
    if !f  return;
    index := vk_swapchain_acquire(*swapchain, f.acquired, 100_000_000);
    if index < 0  return;
    vkResetFences(vk.device, 1, *f.fence);
    vkResetCommandBuffer(f.cmd, 0);
    begin := VkCommandBufferBeginInfo.{flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT};
    vkBeginCommandBuffer(f.cmd, *begin);
    fresh := upload_frame(f);
    image := swapchain.images[index];
    view := swapchain.views[index];
    sw, sh := cast(s32) swapchain.w, cast(s32) swapchain.h;
    drawn := false;
    if fph > 0 && beam_ready() {
        // The beam simulator: the game's frame (through the TV) into the
        // beam's newest picture when there's a new one, then this
        // refresh's band of it (beam.hlsl).
        if fresh || beam_needs_frame(sw, sh) {
            picture := beam_next_target(sw, sh);
            if picture {
                vk_transition(f.cmd, picture, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL);
                draw_window(f, picture.image, picture.view, picture.format, sw, sh, with_overlay = false);
                vk_transition(f.cmd, picture, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
                beam_frame_done();
            }
        }
        vk_barrier(f.cmd, image, VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL);
        drawn = beam_draw(f.cmd, view, swapchain.format, sw, sh, fph, raster, game_settings.beam_gain / 100.0);
        if drawn  overlay_draw(f.cmd, image, view, swapchain.format, sw, sh);
    } else {
        vk_barrier(f.cmd, image, VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL);
    }
    if !drawn  draw_window(f, image, view, swapchain.format, sw, sh);
    vk_barrier(f.cmd, image, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, VK_IMAGE_LAYOUT_PRESENT_SRC_KHR);
    vkEndCommandBuffer(f.cmd);
    wait_stage: VkPipelineStageFlags = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT | VK_PIPELINE_STAGE_TRANSFER_BIT;
    submit := VkSubmitInfo.{
        waitSemaphoreCount = 1, pWaitSemaphores = *f.acquired, pWaitDstStageMask = *wait_stage,
        commandBufferCount = 1, pCommandBuffers = *f.cmd,
        signalSemaphoreCount = 1, pSignalSemaphores = *swapchain.rendered[index],
    };
    lock(*vk.queue_lock);
    result := vkQueueSubmit(vk.queue, 1, *submit, f.fence);
    unlock(*vk.queue_lock);
    if result != VK_SUCCESS { vk_check(result, "vkQueueSubmit"); return; }
    f.used = true;
    if game_window.backend == .WAYLAND  gwl_presenting();
    vk_swapchain_present(*swapchain, index);
    present_count += 1;
}

present_count: s64;   // presents so far (window_test)

// TOKI_BEAM_SHOTS=1 (development): F10 saves each refresh of a CRT frame as
// the beam simulator draws it.
save_beam_pictures :: (dir: string, fph: float) -> s64 {
    w := game_window.width; h := game_window.height;
    if !vk.device || w <= 0 || h <= 0 || fph <= 0 || !beam_ready()  return 0;
    target, ok := vk_image_create(w, h, VK_FORMAT_B8G8R8A8_UNORM, VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT);
    if !ok  return 0;
    defer vk_image_destroy(*target);
    f := offscreen_begin();
    shown_serial = 0;   // the newest frame again
    upload_frame(f);
    for 1..2 {   // the frame as both the newest and the one before
        picture := beam_next_target(w, h);
        if !picture { offscreen_end(f); return 0; }
        vk_transition(f.cmd, picture, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL);
        draw_window(f, picture.image, picture.view, picture.format, w, h, with_overlay = false);
        vk_transition(f.cmd, picture, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
        beam_frame_done();
    }
    if !offscreen_end(f)  return 0;
    count := cast(s64) (fph + 0.999);
    for k: 0..count - 1 {
        f = offscreen_begin();
        vk_transition(f.cmd, *target, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL);
        drew := beam_draw(f.cmd, target.view, target.format, w, h, fph, k / fph, game_settings.beam_gain / 100.0);
        if !offscreen_end(f) || !drew  return k;
        if !save_target(*target, tprint("%/beam_%.png", dir, k))  return k;
    }
    return count;
}

// The window's picture as it's shown, drawn again offscreen and saved as a
// PNG (F10 with TOKI_WINDOW_SHOTS=1; TOKI_WINDOW_SHOT_FRAME).
save_window_picture :: (path: string) -> bool {
    w := game_window.width; h := game_window.height;
    if !vk.device || w <= 0 || h <= 0  return false;
    target, ok := vk_image_create(w, h, VK_FORMAT_B8G8R8A8_UNORM, VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT);
    if !ok  return false;
    defer vk_image_destroy(*target);
    f := offscreen_begin();
    shown_serial = 0;   // the newest frame again
    upload_frame(f);
    vk_transition(f.cmd, *target, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL);
    draw_window(f, target.image, target.view, target.format, w, h);
    if !offscreen_end(f)  return false;
    return save_target(*target, path);
}

// The function keys: change a setting, say so on screen, and keep it
// (--settings).
present_next_crt :: () {
    crt_set_preset(cast(Crt_Preset) ((cast(s64) crt_preset + 1) % CRT_PRESET_NAMES.count));
    game_notify("TV", CRT_PRESET_TITLES[cast(s64) crt_preset]);
    game_settings_save();
}

present_toggle_curvature :: () {
    crt_set_curvature(!crt_curvature);
    game_notify("Screen curvature", ifx crt_curvature then "On" else "Off");
    game_settings_save();
}

present_next_white :: () {
    crt_set_white(cast(Crt_White) ((cast(s64) crt_white + 1) % CRT_WHITE_NAMES.count));
    game_notify("Colour temperature", crt_white_title(crt_white));
    game_settings_save();
}

#scope_file

PRESENT_VS_SPIRV :: #run,host -> string {
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../.build/gen/present_vs.spv", #filepath));
    assert(ok, "Missing present_vs.spv (built by native/build.jai or app/build.jai)");
    return data;
};
PRESENT_PS_SPIRV :: #run,host -> string {
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../.build/gen/present_ps.spv", #filepath));
    assert(ok, "Missing present_ps.spv (built by native/build.jai or app/build.jai)");
    return data;
};

FRAMES :: 2;
CONSTANTS :: 256;   // the shader's constants, then the frame's pixels

Frame :: struct {
    pool:     VkCommandPool;
    cmd:      VkCommandBuffer;
    fence:    VkFence;
    acquired: VkSemaphore;
    staging:  Vk_Buffer;   // constants, then the game's frame when it's new
    used:     bool;
}

Present_Constants :: struct { uv_scale: [2] float32; pad: [2] float32; }

frames: [FRAMES] Frame;
frame_index: s64;
swapchain: Vk_Swapchain;
vs, ps:   VkShaderModule;
sampler:  VkSampler;
texture:  Vk_Image;      // FRAME_MAX_W x FRAME_MAX_H, BGRA8
pipelines: [..] struct { format: VkFormat; pipeline: VkPipeline; };
shown_serial: u64;
frame_w, frame_h: s32;

// A command buffer for drawing offscreen (window pictures), with nothing
// else in flight: frame 0's, after the device is idle.
offscreen_begin :: () -> *Frame {
    lock(*vk.queue_lock);
    vkDeviceWaitIdle(vk.device);   // the frames' staging buffers are free
    unlock(*vk.queue_lock);
    for * frames  it.used = false;
    f := *frames[0];
    vkResetFences(vk.device, 1, *f.fence);
    vkResetCommandBuffer(f.cmd, 0);
    begin := VkCommandBufferBeginInfo.{flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT};
    vkBeginCommandBuffer(f.cmd, *begin);
    return f;
}

// Submits and waits.
offscreen_end :: (f: *Frame) -> bool {
    vkEndCommandBuffer(f.cmd);
    submit := VkSubmitInfo.{commandBufferCount = 1, pCommandBuffers = *f.cmd};
    lock(*vk.queue_lock);
    result := vkQueueSubmit(vk.queue, 1, *submit, f.fence);
    unlock(*vk.queue_lock);
    if result != VK_SUCCESS  return false;
    return vkWaitForFences(vk.device, 1, *f.fence, VK_TRUE, 5_000_000_000) == VK_SUCCESS;
}

// An offscreen BGRA8 image as a PNG (opaque).
save_target :: (target: *Vk_Image, path: string) -> bool {
    bgra := vk_read_image(target);
    if !bgra.count  return false;
    defer array_free(bgra);
    for i: 0..target.w * target.h - 1  bgra[i * 4 + 3] = 255;
    return write_png_bgra(path, target.w, target.h, bgra);
}

next_frame :: () -> *Frame {
    frame_index = (frame_index + 1) % FRAMES;
    f := *frames[frame_index];
    if f.used {
        if vkWaitForFences(vk.device, 1, *f.fence, VK_TRUE, 2_000_000_000) != VK_SUCCESS  return null;
        f.used = false;
    }
    return f;
}

// The game's newest frame into the texture, in `f`'s command buffer (when
// there's a new one: fresh).
upload_frame :: (f: *Frame) -> fresh: bool {
    s := *runtime.screen;
    lock(*s.lock);
    fresh := s.latest.serial != shown_serial;
    if fresh {
        shown_serial = s.latest.serial;
        frame_w = s.latest.w; frame_h = s.latest.h;
        if frame_w > 0 && frame_h > 0  memcpy(f.staging.mapped + CONSTANTS, s.latest.pixels.data, FRAME_MAX_W * frame_h * 4);
    }
    unlock(*s.lock);
    if !fresh || frame_w <= 0 || frame_h <= 0  return fresh;
    vk_transition(f.cmd, *texture, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL);
    region := VkBufferImageCopy.{
        bufferOffset = CONSTANTS, bufferRowLength = FRAME_MAX_W,
        imageSubresource = .{aspectMask = VK_IMAGE_ASPECT_COLOR_BIT, layerCount = 1},
        imageExtent = .{cast(u32) frame_w, cast(u32) frame_h, 1},
    };
    vkCmdCopyBufferToImage(f.cmd, f.staging.buffer, texture.image, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, *region);
    vk_transition(f.cmd, *texture, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
    return true;
}

pipeline_for :: (format: VkFormat) -> VkPipeline {
    for pipelines  if it.format == format  return it.pipeline;
    p := vk_pipeline(.{vs = vs, ps = ps, format = format, topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST});
    if p {
        e := array_add(*pipelines);
        e.format = format;
        e.pipeline = p;
    }
    return p;
}

// The frame, letterboxed 4:3, into `view` (w x h, COLOR_ATTACHMENT_OPTIMAL),
// through the CRT when a TV is chosen, then the overlay.
draw_window :: (f: *Frame, image: VkImage, view: VkImageView, format: VkFormat, w: s32, h: s32, with_overlay := true) {
    if crt_preset != .OFF && crt_ready() && frame_w > 0 && frame_h > 0 {
        crt_present(*texture, frame_w, frame_h, frame_w, shown_serial, *crt_looks[cast(s64) crt_preset], cast(s64) crt_preset,
                    crt_settings_serial, crt_curvature, crt_white_kelvin(), f.cmd, view, format, w, h);
        if with_overlay  overlay_draw(f.cmd, image, view, format, w, h);
        return;
    }
    vk_begin_drawing(f.cmd, view, w, h, clear = true);
    pipeline := pipeline_for(format);
    if pipeline && frame_w > 0 && frame_h > 0 {
        ww := cast(float) w; wh := cast(float) h;
        vw := ww; vh := ww * 3 / 4;
        if vh > wh { vh = wh; vw = wh * 4 / 3; }
        vk_viewport(f.cmd, (ww - vw) / 2, (wh - vh) / 2, vw, vh);
        c := cast(*Present_Constants) f.staging.mapped;
        c.uv_scale = .[cast(float32) frame_w / FRAME_MAX_W, cast(float32) frame_h / FRAME_MAX_H];
        vkCmdBindPipeline(f.cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline);
        vk_push_bindings(f.cmd, .{cbuffer0 = f.staging.buffer, cbuffer0_size = size_of(Present_Constants), texture0 = texture.view, sampler0 = sampler});
        vkCmdDraw(f.cmd, 3, 1, 0, 0);
    }
    vkCmdEndRendering(f.cmd);
    if with_overlay  overlay_draw(f.cmd, image, view, format, w, h);   // the Esc window and notifications
}
