// The overlay on Linux (overlay.jai): drawn with Vulkan (overlay.hlsl
// compiled to SPIR-V), text rasterized by FreeType (linked into the
// program) from the embedded fonts, and the game window's events, already
// in Os_Event form (game_window_linux.jai calls overlay_event first for
// every key and mouse event).

// An event of the game's window for the overlay. True when it took it: Esc
// opens the window; while it's open, the mouse and the keyboard are its.
overlay_event :: (e: *Os_Event) -> bool {
    o := *overlay;
    if !o.open {
        if e.kind == .KEY_DOWN && e.vk == 0x1B && !e.repeat {
            overlay_open_menu();
            return true;
        }
        return false;
    }
    if game_menu_hooks.message {
        game_menu_hooks.message(e);
        return true;
    }
    // tkn: the "Paused" card.
    if e.kind == .KEY_DOWN {
        if !e.repeat  overlay_card_key(e.vk);
    } else if e.kind == .MOUSE_DOWN && e.button == 1 {
        overlay_close_menu();
    }
    return true;
}

overlay_init :: () -> bool {
    g := *ov_gpu;
    g.vs = vk_shader(OV_VS_SPIRV);
    g.ps = vk_shader(OV_PS_SPIRV);
    if !g.vs || !g.ps { print("The overlay's shaders couldn't be loaded\n"); return false; }
    g.sampler = vk_sampler(.LINEAR);
    ok: bool;
    g.atlas, ok = vk_image_create(OV_ATLAS, OV_ATLAS, VK_FORMAT_R8_UNORM, VK_IMAGE_USAGE_SAMPLED_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT);
    if !g.sampler || !ok  return false;
    ov_atlas_reset();

    // The fonts, from the embedded files.
    if FT_Init_FreeType(*g.library) != 0 { print("FreeType didn't start\n"); return false; }
    for OV_FONT_FILES {
        if FT_New_Memory_Face(g.library, it.data, it.count, 0, *g.faces[it_index]) != 0 {
            print("Couldn't load the settings page's font\n");
            return false;
        }
    }
    overlay.ready = true;
    return true;
}

// Draw the notification, the badge or the card (or the Esc window, through
// its hook) over `view` (`image`, in COLOR_ATTACHMENT_OPTIMAL, `format`)
// in `cmd`.
overlay_draw :: (cmd: VkCommandBuffer, image: VkImage, view: VkImageView, format: VkFormat, width: s32, height: s32) {
    o := *overlay;
    g := *ov_gpu;
    if !o.ready || width <= 0 || height <= 0  return;
    if o.open && game_menu_hooks.draw {
        t := Overlay_Target.{vk.device, vk.queue, cmd, image, view, cast(u32) format};
        game_menu_hooks.draw(*t, width, height);
        return;
    }
    if !overlay_build(width, height)  return;

    if o.atlas_dirty {
        vk_upload(*g.atlas, 0, 0, OV_ATLAS, OV_ATLAS, o.atlas.data, OV_ATLAS, 1);   // waits: rare (new glyphs)
        o.atlas_dirty = false;
    }
    // One of a few buffers in turn (the frames in flight may still read the others).
    g.slot = (g.slot + 1) % OV_SLOTS;
    buffer := *g.buffers[g.slot];
    bytes := CONSTANTS + o.verts.count * size_of(Ov_Vertex);
    if buffer.size < bytes {
        vk_buffer_destroy(buffer);
        ok: bool;
        buffer.*, ok = vk_buffer_create(max(bytes * 2, 64 * 1024), VK_BUFFER_USAGE_VERTEX_BUFFER_BIT | VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT);
        if !ok  return;
    }
    screen := float32.[cast(float32) width, cast(float32) height, 0, 0];
    memcpy(buffer.mapped, screen.data, 16);
    memcpy(buffer.mapped + CONSTANTS, o.verts.data, o.verts.count * size_of(Ov_Vertex));

    pipeline := pipeline_for(format);
    if !pipeline  return;
    vk_begin_drawing(cmd, view, width, height, clear = false);
    vkCmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline);
    offset: VkDeviceSize = CONSTANTS;
    vkCmdBindVertexBuffers(cmd, 0, 1, *buffer.buffer, *offset);
    vk_push_bindings(cmd, .{cbuffer0 = buffer.buffer, cbuffer0_size = 16, texture0 = g.atlas.view, sampler0 = g.sampler});
    vkCmdDraw(cmd, cast(u32) o.verts.count, 1, 0, 0);
    vkCmdEndRendering(cmd);
}

// One glyph from FreeType: its coverage and metrics, at `size` pixels to
// the em (as GDI's CreateFont with -size), on whole pixels.
ov_raster_glyph :: (font: Ov_Font, size: s32, cp: u32) -> Ov_Raster {
    r: Ov_Raster;
    face := ov_gpu.faces[font];
    if !face  return r;
    FT_Set_Pixel_Sizes(face, 0, cast(u32) size);
    index := FT_Get_Char_Index(face, cp);
    if !index {
        r.advance = size / 3;   // not in the font: a gap, as on Windows
        return r;
    }
    if FT_Load_Glyph(face, index, LOAD_TARGET_LIGHT) != 0  return r;
    slot := face.glyph;
    r.advance = cast(s32) ((slot.advance.x + 32) >> 6);
    if FT_Render_Glyph(slot, .NORMAL) != 0  return r;
    bitmap := *slot.bitmap;
    w := cast(s32) bitmap.width;
    h := cast(s32) bitmap.rows;
    if w <= 0 || h <= 0 || w > 512 || h > 512  return r;   // a space
    pixels := NewArray(w * h, u8,, temp);
    for y: 0..h - 1  memcpy(pixels.data + y * w, bitmap.buffer + y * bitmap.pitch, w);
    r.w, r.h = w, h;
    r.left = slot.bitmap_left;
    r.top = slot.bitmap_top;
    r.pixels = pixels;
    return r;
}

#scope_file

#import "freetype";

LOAD_TARGET_LIGHT :: 0x1_0000;   // FT_LOAD_TARGET_LIGHT: hinted only vertically, the shapes kept (as CoreText)
OV_SLOTS :: 4;
CONSTANTS :: 256;   // the screen size, then the vertices

ov_gpu: struct {
    vs, ps:   VkShaderModule;
    sampler:  VkSampler;
    atlas:    Vk_Image;                 // R8, OV_ATLAS square
    pipelines: [..] struct { format: VkFormat; pipeline: VkPipeline; };
    buffers:  [OV_SLOTS] Vk_Buffer;
    slot:     s64;
    library:  FT_Library;
    faces:    [3] FT_Face;              // Ov_Font's order
};

OV_VS_SPIRV :: #run,host -> string {
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../.build/gen/overlay_vs.spv", #filepath));
    assert(ok, "Missing overlay_vs.spv (built by native/build.jai or app/build.jai)");
    return data;
};
OV_PS_SPIRV :: #run,host -> string {
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../.build/gen/overlay_ps.spv", #filepath));
    assert(ok, "Missing overlay_ps.spv (built by native/build.jai or app/build.jai)");
    return data;
};

pipeline_for :: (format: VkFormat) -> VkPipeline {
    g := *ov_gpu;
    for g.pipelines  if it.format == format  return it.pipeline;
    #assert size_of(Ov_Vertex) == 52;
    attributes := Vk_Attribute.[
        .{VK_FORMAT_R32G32_SFLOAT, 0},          // pos
        .{VK_FORMAT_R32G32_SFLOAT, 8},          // uv
        .{VK_FORMAT_R32G32B32A32_SFLOAT, 16},   // color
        .{VK_FORMAT_R32G32B32A32_SFLOAT, 32},   // shape
        .{VK_FORMAT_R32_SFLOAT, 48},            // kind
    ];
    p := vk_pipeline(.{vs = g.vs, ps = g.ps, format = format, blend = .PREMULTIPLIED, attributes = attributes,
                       stride = size_of(Ov_Vertex), topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST});
    if p {
        e := array_add(*g.pipelines);
        e.format = format;
        e.pipeline = p;
    }
    return p;
}
