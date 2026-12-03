// The CRT beam simulator on Linux: beam_d3d11.jai's procedures with Vulkan
// (beam.hlsl compiled to SPIR-V). Two pictures at the window's size, the
// newest game frame and the one before, drawn by the presenter
// (draw_window, through the CRT); each refresh draws this refresh's band of
// them into the swapchain image. The window thread only.

beam_ready :: () -> bool { return beam.ready; }

beam_init :: () -> bool {
    b := *beam;
    b.vs = vk_shader(BEAM_VS_SPIRV);
    b.ps = vk_shader(BEAM_PS_SPIRV);
    if !b.vs || !b.ps  return false;
    b.sampler = vk_sampler(.POINT);
    ok: bool;
    b.constants, ok = vk_buffer_create(RING * SLOT, VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT);
    b.ready = b.sampler && ok;
    return b.ready;
}

// The picture to draw the next game frame into (BGRA8, at the window's
// size), left in COLOR_ATTACHMENT_OPTIMAL by beam_next_target's caller's
// transition. Afterwards beam_frame_done makes it the newest.
beam_next_target :: (w: s32, h: s32) -> *Vk_Image {
    b := *beam;
    if w != b.w || h != b.h {
        if b.tex[0].image || b.tex[1].image {
            lock(*vk.queue_lock);
            vkDeviceWaitIdle(vk.device);   // (a frame in flight may read the old ones)
            unlock(*vk.queue_lock);
        }
        for 0..1 {
            vk_image_destroy(*b.tex[it]);
            ok: bool;
            b.tex[it], ok = vk_image_create(w, h, VK_FORMAT_B8G8R8A8_UNORM, VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_SAMPLED_BIT);
            if !ok { b.w, b.h = 0, 0; return null; }
        }
        b.w = w; b.h = h;
        b.frames = 0;
    }
    return *b.tex[1 - b.newest];
}

beam_needs_frame :: (w: s32, h: s32) -> bool { return w != beam.w || h != beam.h || beam.frames == 0; }

beam_frame_done :: () {
    beam.newest = 1 - beam.newest;
    beam.frames += 1;
}

// This refresh's band into `view` (w x h, `format`, in
// COLOR_ATTACHMENT_OPTIMAL), recorded into `cmd`. The pictures must have
// been moved to shader reading (the presenter does it after drawing one).
beam_draw :: (cmd: VkCommandBuffer, view: VkImageView, format: VkFormat, w: s32, h: s32, fph: float, raster: float, gain: float) -> bool {
    b := *beam;
    if !b.ready || b.frames < 1 || w != b.w || h != b.h  return false;
    pipeline := pipeline_for(format);
    if !pipeline  return false;
    newest := *b.tex[b.newest];
    older := ifx b.frames >= 2 then *b.tex[1 - b.newest] else newest;
    vk_transition(cmd, newest, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
    vk_transition(cmd, older, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
    b.slot = (b.slot + 1) % RING;
    offset := b.slot * SLOT;
    c := float32.[fph, raster, gain, 0];
    memcpy(b.constants.mapped + offset, c.data, 16);
    vk_begin_drawing(cmd, view, w, h, clear = false);   // every pixel is drawn
    vk_viewport(cmd, 0, 0, cast(float) w, cast(float) h);
    vkCmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline);
    vk_push_bindings(cmd, .{cbuffer0 = b.constants.buffer, cbuffer0_offset = cast(u64) offset, cbuffer0_size = 16,
                            texture0 = newest.view, texture1 = older.view, sampler0 = b.sampler});
    vkCmdDraw(cmd, 3, 1, 0, 0);
    vkCmdEndRendering(cmd);
    return true;
}

#scope_file

RING :: 8;
SLOT :: 256;

beam: struct {
    ready:    bool;
    vs, ps:   VkShaderModule;
    sampler:  VkSampler;
    constants: Vk_Buffer;
    slot:     s64;
    pipelines: [..] struct { format: VkFormat; pipeline: VkPipeline; };
    tex:      [2] Vk_Image;
    w, h:     s32;
    newest:   s32;
    frames:   s64;     // drawn since the size changed
};

pipeline_for :: (format: VkFormat) -> VkPipeline {
    b := *beam;
    for b.pipelines  if it.format == format  return it.pipeline;
    p := vk_pipeline(.{vs = b.vs, ps = b.ps, format = format, topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST});
    if p {
        e := array_add(*b.pipelines);
        e.format = format;
        e.pipeline = p;
    }
    return p;
}

BEAM_VS_SPIRV :: #run,host -> string {
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../.build/gen/beam_vs.spv", #filepath));
    assert(ok, "Missing beam_vs.spv (built by native/build.jai)");
    return data;
};
BEAM_PS_SPIRV :: #run,host -> string {
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../.build/gen/beam_ps.spv", #filepath));
    assert(ok, "Missing beam_ps.spv (built by native/build.jai)");
    return data;
};
