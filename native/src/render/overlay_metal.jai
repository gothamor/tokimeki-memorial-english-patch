// The overlay on macOS (overlay.jai): drawn with Metal (overlay.metal,
// overlay.hlsl's twin), text rasterized by CoreText from the embedded fonts,
// and the game view's events translated for it (game_window_macos.jai calls
// overlay_event first for every key and mouse event).

// An event of the game's view for the overlay. True when it took it: Esc
// opens the window; while it's open, the mouse and the keyboard are its.
overlay_event :: (event: *void) -> bool {
    o := *overlay;
    type := objc_msg(event, "type", u64);
    KEY_DOWN :: 10;
    LEFT_DOWN :: 1;
    if !o.open {
        if type == KEY_DOWN && objc_msg(event, "keyCode", u16) == 0x35 /* Escape */ && !objc_msg(event, "isARepeat", s8) {
            overlay_open_menu();
            return true;
        }
        return false;
    }
    if game_menu_hooks.message {
        e := Os_Event.{event};
        game_menu_hooks.message(*e);
        return true;
    }
    // tkn: the "Paused" card.
    if type == KEY_DOWN {
        if !objc_msg(event, "isARepeat", s8)  overlay_card_key(mac_keycode_to_vk(objc_msg(event, "keyCode", u16)));
    } else if type == LEFT_DOWN {
        overlay_close_menu();
    }
    return true;
}

overlay_init :: (device: *void, queue: *void) -> bool {
    g := *ov_gpu;
    g.device = device;
    g.queue = queue;
    error: *void;
    library := objc_msg(device, "newLibraryWithSource:options:error:", *void, ns_string(OV_SOURCE), cast(*void) null, *error);
    if !library {
        print("overlay.metal didn't compile: %\n", ifx error then from_ns_string(objc_msg(error, "localizedDescription", *void)) else "");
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
    // Premultiplied alpha.
    objc_send(color, "setBlendingEnabled:", YES_);
    objc_send(color, "setSourceRGBBlendFactor:", cast(u64) 1 /* One */);
    objc_send(color, "setDestinationRGBBlendFactor:", cast(u64) 5 /* OneMinusSourceAlpha */);
    objc_send(color, "setSourceAlphaBlendFactor:", cast(u64) 1);
    objc_send(color, "setDestinationAlphaBlendFactor:", cast(u64) 5);
    g.pipeline = objc_msg(device, "newRenderPipelineStateWithDescriptor:error:", *void, desc, *error);
    if !g.pipeline { print("The overlay's pipeline couldn't be made\n"); return false; }

    td := objc_msg(objc_class("MTLTextureDescriptor"), "texture2DDescriptorWithPixelFormat:width:height:mipmapped:", *void,
                   cast(u64) 10 /* R8Unorm */, cast(u64) OV_ATLAS, cast(u64) OV_ATLAS, NO_);
    objc_send(td, "setUsage:", cast(u64) 1 /* ShaderRead */);
    objc_send(td, "setStorageMode:", cast(u64) 1 /* Managed: filled with replaceRegion */);
    g.atlas = objc_msg(device, "newTextureWithDescriptor:", *void, td);
    if !g.atlas  return false;
    ov_atlas_reset();

    // The fonts, from the embedded files.
    for OV_FONT_FILES {
        data := CFDataCreate(null, it.data, it.count);
        provider := CGDataProviderCreateWithCFData(data);
        CFRelease(data);
        g.fonts[it_index] = CGFontCreateWithDataProvider(provider);
        CGDataProviderRelease(provider);
        if !g.fonts[it_index] { print("Couldn't load the settings page's font\n"); return false; }
    }
    g.gray = CGColorSpaceCreateDeviceGray();
    overlay.ready = true;
    return true;
}

// Draw the notification, the badge or the card (or the Esc window, through
// its hook) over `target` (the drawable's texture, BGRA8) in command_buffer.
overlay_draw :: (command_buffer: *void, target: *void, width: s32, height: s32) {
    o := *overlay;
    g := *ov_gpu;
    if !o.ready || width <= 0 || height <= 0  return;
    if o.open && game_menu_hooks.draw {
        t := Overlay_Target.{g.device, g.queue, command_buffer, target};
        game_menu_hooks.draw(*t, width, height);
        return;
    }
    if !overlay_build(width, height)  return;

    if o.atlas_dirty {
        region := Ov_Region.{size = .{OV_ATLAS, OV_ATLAS, 1}};
        objc_send(g.atlas, "replaceRegion:mipmapLevel:withBytes:bytesPerRow:", region, cast(u64) 0, cast(*void) o.atlas.data, cast(u64) OV_ATLAS);
        o.atlas_dirty = false;
    }
    bytes := o.verts.count * size_of(Ov_Vertex);
    buffer := objc_msg(g.device, "newBufferWithBytes:length:options:", *void, cast(*void) o.verts.data, cast(u64) bytes, cast(u64) 0 /* Shared */);
    if !buffer  return;
    defer objc_send(buffer, "release");   // the command buffer keeps it until it's done

    pass := objc_msg(objc_class("MTLRenderPassDescriptor"), "renderPassDescriptor", *void);
    a := objc_msg(objc_msg(pass, "colorAttachments", *void), "objectAtIndexedSubscript:", *void, cast(u64) 0);
    objc_send(a, "setTexture:", target);
    objc_send(a, "setLoadAction:", cast(u64) 1 /* Load: over the picture */);
    objc_send(a, "setStoreAction:", cast(u64) 1 /* Store */);
    encoder := objc_msg(command_buffer, "renderCommandEncoderWithDescriptor:", *void, pass);
    screen := float32.[cast(float32) width, cast(float32) height, 0, 0];
    objc_send(encoder, "setRenderPipelineState:", g.pipeline);
    objc_send(encoder, "setVertexBuffer:offset:atIndex:", buffer, cast(u64) 0, cast(u64) 0);
    objc_send(encoder, "setVertexBytes:length:atIndex:", cast(*void) screen.data, cast(u64) 16, cast(u64) 1);
    objc_send(encoder, "setFragmentTexture:atIndex:", g.atlas, cast(u64) 0);
    objc_send(encoder, "drawPrimitives:vertexStart:vertexCount:", cast(u64) 3 /* Triangle */, cast(u64) 0, cast(u64) o.verts.count);
    objc_send(encoder, "endEncoding");
}

// One glyph from CoreText: its coverage and metrics, at `size` pixels to
// the em (as GDI's CreateFont with -size), placed on whole pixels.
ov_raster_glyph :: (font: Ov_Font, size: s32, cp: u32) -> Ov_Raster {
    r: Ov_Raster;
    ct := ov_ct_font(font, size);
    if !ct  return r;
    chars: [2] u16;
    n: s64 = 1;
    if cp >= 0x10000 {
        c := cp - 0x10000;
        chars[0] = cast(u16) (0xD800 + (c >> 10));
        chars[1] = cast(u16) (0xDC00 + (c & 0x3FF));
        n = 2;
    } else {
        chars[0] = cast(u16) cp;
    }
    glyphs: [2] u16;
    if !CTFontGetGlyphsForCharacters(ct, chars.data, glyphs.data, n) || !glyphs[0] {
        r.advance = size / 3;   // not in the font: a gap, as on Windows
        return r;
    }
    advance: CGSize;
    CTFontGetAdvancesForGlyphs(ct, 0, glyphs.data, *advance, 1);
    r.advance = cast(s32) (advance.width + 0.5);
    box: CGRect;
    CTFontGetBoundingRectsForGlyphs(ct, 0, glyphs.data, *box, 1);
    if box.size.width <= 0 || box.size.height <= 0  return r;   // a space

    // The ink's box on whole pixels, one pixel of room around it for the
    // antialiased edge.
    floor_ :: (v: float64) -> s32 { i := cast(s32) v; return ifx cast(float64) i > v then i - 1 else i; }
    left   := floor_(box.origin.x) - 1;
    bottom := floor_(box.origin.y) - 1;
    right  := -floor_(-(box.origin.x + box.size.width)) + 1;
    top    := -floor_(-(box.origin.y + box.size.height)) + 1;
    w := right - left;
    h := top - bottom;
    if w <= 0 || h <= 0 || w > 512 || h > 512  return r;
    pixels := NewArray(w * h, u8,, temp);
    cg := CGBitmapContextCreate(pixels.data, cast(u64) w, cast(u64) h, 8, cast(u64) w, ov_gpu.gray, 0 /* kCGImageAlphaNone */);
    if !cg  return r;
    defer CGContextRelease(cg);
    CGContextSetShouldSmoothFonts(cg, false);   // no extra weight: as GDI's grey levels
    CGContextSetGrayFillColor(cg, 1, 1);
    // The bitmap's first row is its top; CoreGraphics counts y up from the
    // bottom, so the baseline is -bottom pixels up.
    origin := CGPoint.{cast(float64) -left, cast(float64) -bottom};
    CTFontDrawGlyphs(ct, glyphs.data, *origin, 1, cg);
    r.w, r.h = w, h;
    r.left = left;
    r.top = top;
    r.pixels = pixels;
    return r;
}

#scope_file

ov_gpu: struct {
    device:   *void;
    queue:    *void;
    pipeline: *void;
    atlas:    *void;                    // R8, OV_ATLAS square
    fonts:    [3] *void;                // CGFontRef, Ov_Font's order
    gray:     *void;                    // CGColorSpaceRef
    faces:    Table(u64, *void);        // (font, size) -> CTFontRef
};

OV_SOURCE :: #run,host -> string {   // embedded: compiled at startup (no Metal toolchain needed)
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/overlay.metal", #filepath));
    assert(ok, "Missing overlay.metal");
    return data;
};

ov_ct_font :: (font: Ov_Font, size: s32) -> *void {
    g := *ov_gpu;
    key := ((cast(u64) font) << 32) | cast(u64) size;
    found, f := table_find(*g.faces, key);
    if found  return f;
    f = CTFontCreateWithGraphicsFont(g.fonts[font], cast(float64) size, null, null);
    table_set(*g.faces, key, f);
    return f;
}

Ov_Size3 :: struct { w, h, d: u64; }
Ov_Region :: struct { origin: Ov_Size3; size: Ov_Size3; }
CGSize  :: struct { width, height: float64; }
CGPoint :: struct { x, y: float64; }
CGRect  :: struct { origin: CGPoint; size: CGSize; }

corefoundation_ov :: #library,system "CoreFoundation";
coregraphics_ov   :: #library,system "CoreGraphics";
coretext_ov       :: #library,system,link_always "CoreText";

CFDataCreate :: (allocator: *void, bytes: *u8, length: s64) -> *void #foreign corefoundation_ov;
CFRelease :: (cf: *void) #foreign corefoundation_ov;
CGDataProviderCreateWithCFData :: (data: *void) -> *void #foreign coregraphics_ov;
CGDataProviderRelease :: (provider: *void) #foreign coregraphics_ov;
CGFontCreateWithDataProvider :: (provider: *void) -> *void #foreign coregraphics_ov;
CGColorSpaceCreateDeviceGray :: () -> *void #foreign coregraphics_ov;
CGBitmapContextCreate :: (data: *void, width: u64, height: u64, bits_per_component: u64, bytes_per_row: u64, space: *void, info: u32) -> *void #foreign coregraphics_ov;
CGContextRelease :: (c: *void) #foreign coregraphics_ov;
CGContextSetShouldSmoothFonts :: (c: *void, should: bool) #foreign coregraphics_ov;
CGContextSetGrayFillColor :: (c: *void, gray: float64, alpha: float64) #foreign coregraphics_ov;
CTFontCreateWithGraphicsFont :: (font: *void, size: float64, matrix: *void, attributes: *void) -> *void #foreign coretext_ov;
CTFontGetGlyphsForCharacters :: (font: *void, characters: *u16, glyphs: *u16, count: s64) -> bool #foreign coretext_ov;
CTFontGetAdvancesForGlyphs :: (font: *void, orientation: u32, glyphs: *u16, advances: *CGSize, count: s64) -> float64 #foreign coretext_ov;
CTFontGetBoundingRectsForGlyphs :: (font: *void, orientation: u32, glyphs: *u16, rects: *CGRect, count: s64) -> CGRect #foreign coretext_ov;
CTFontDrawGlyphs :: (font: *void, glyphs: *u16, positions: *CGPoint, count: u64, cg: *void) #foreign coretext_ov;
