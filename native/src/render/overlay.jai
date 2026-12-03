// Esc's window and the on-screen notifications, drawn over the game by the
// presenter (present_d3d11.jai, overlay_draw) at the window's own
// resolution, after the picture and the CRT display: they never touch the
// frame, screenshots or VRAM.
//
// Esc opens Game Properties over the game and pauses it
// (runtime_frame_hook waits between frames while it's open). The window
// itself is the launcher's (app/src/ui/desk/game_menu.jai: the ときめき OS
// look, its widgets and pages), which the launcher's play mode plugs in
// through `game_menu_hooks`; it gets the window's mouse and keyboard
// messages and the gamepads while it's open. tkn has no launcher inside:
// there Esc shows a small "Paused" card (Esc back, Q quits).
//
// game_notify shows a short notification at the top of the window ("TV
// Trinitron, S-Video"), for a setting changed by a function key, or
// anything else worth a word (F10's screenshot).
//
// Text: the launcher's font (M PLUS Rounded 1c, app/assets/fonts, SIL OFL),
// embedded, registered privately with GDI and rasterized by
// GetGlyphOutline at the exact pixel size into a glyph atlas, so it's sharp
// at any window size and needs nothing at build time but the shaders.
// Main (window) thread only.

// The Esc window, when the program has one (the launcher's play mode).
Game_Menu_Hooks :: struct {
    draw:    (device: *ID3D11Device, ctx: *ID3D11DeviceContext, rtv: *ID3D11RenderTargetView, width: s32, height: s32);
    message: (hwnd: HWND, msg: u32, wparam: WPARAM, lparam: LPARAM) -> bool;   // the mouse and keys while it's open
    cursor:  () -> *void;              // the mouse cursor it wants (an HCURSOR)
    opened:  ();
    closing: ();                       // about to close (Esc, Resume, Quit): write what's pending
    pad:     (buttons: u16, pressed: u16);
}
game_menu_hooks: Game_Menu_Hooks;

// Show a notification: what changed, and its new value. Replaces the one
// showing.
game_notify :: (title: string, value: string) {
    o := *overlay;
    free(o.toast_title);
    free(o.toast_value);
    o.toast_title = copy_string(title);
    o.toast_value = copy_string(value);
    o.toast_start = seconds_since_init();
}

overlay_menu_open :: () -> bool { return overlay.open; }

overlay_open_menu :: () {
    o := *overlay;
    if o.open  return;
    o.open = true;
    o.pad_last = 0xFFFF;   // a button already held doesn't count
    input_release_all();
    game_window.mouse_buttons = 0;
    runtime.screen.menu_open = true;
    if game_menu_hooks.opened  game_menu_hooks.opened();
}

overlay_close_menu :: () {
    o := *overlay;
    if !o.open  return;
    if game_menu_hooks.closing  game_menu_hooks.closing();
    o.open = false;
    input_release_all();   // the key that closed it doesn't reach the game
    runtime.screen.menu_open = false;
}

// Quits as closing the window does (memory cards written).
overlay_quit_game :: () {
    if game_menu_hooks.closing && overlay.open  game_menu_hooks.closing();
    runtime.screen.quit = true;
}

// A window message for the overlay (game_window_proc). True when it took
// it: Esc opens the window; while it's open, the mouse and the keyboard
// are its.
overlay_message :: (hwnd: HWND, msg: u32, wparam: WPARAM, lparam: LPARAM) -> bool {
    o := *overlay;
    WM_KEYDOWN_ :: 0x0100; WM_SYSKEYDOWN_ :: 0x0104;
    if !o.open {
        if msg == WM_KEYDOWN_ && wparam == 0x1B && !(lparam & (1 << 30)) { overlay_open_menu(); return true; }
        return false;
    }
    if game_menu_hooks.message {
        game_menu_hooks.message(hwnd, msg, wparam, lparam);
        // Every mouse and key message is the window's (not the game's),
        // except Alt's own system keys, which Windows still handles.
        return msg != WM_SYSKEYDOWN_ && msg != 0x0105;
    }
    // tkn: the "Paused" card.
    if msg == WM_KEYDOWN_ {
        if lparam & (1 << 30)  return true;
        if wparam == 0x51 /* Q */  overlay_quit_game();
        else if wparam == 0x1B || wparam == 0x0D || wparam == 0x20 || wparam == 0x08 || wparam == 0x43 || wparam == 0x58  overlay_close_menu();
        return true;
    }
    if msg == 0x0201 /* WM_LBUTTONDOWN */ { overlay_close_menu(); return true; }
    return msg != WM_SYSKEYDOWN_ && msg != 0x0105;
}

// The mouse cursor while the window is open (null: the arrow).
overlay_cursor :: () -> *void {
    if overlay.open && game_menu_hooks.cursor  return game_menu_hooks.cursor();
    return null;
}

// The gamepads, while the game is paused (runtime_play polls them then).
overlay_pad :: (buttons: u16) {
    o := *overlay;
    if !o.open  return;
    pressed := buttons & ~o.pad_last;
    o.pad_last = buttons;
    if game_menu_hooks.pad { game_menu_hooks.pad(buttons, pressed); return; }
    if pressed & (PAD_CROSS | PAD_START | PAD_CIRCLE)  overlay_close_menu();
}

overlay_init :: (device: *ID3D11Device) -> bool {
    o := *overlay;
    o.device = device;
    if !ov_ok(ID3D11Device_CreateVertexShader(device, OV_VS.data, xx OV_VS.count, null, *o.vs), "CreateVertexShader(overlay)")  return false;
    if !ov_ok(ID3D11Device_CreatePixelShader(device, OV_PS.data, xx OV_PS.count, null, *o.ps), "CreatePixelShader(overlay)")  return false;
    layout := D3D11_INPUT_ELEMENT_DESC.[
        .{SemanticName = "POSITION".data, Format = .R32G32_FLOAT,       AlignedByteOffset = 0,  InputSlotClass = .VERTEX_DATA},
        .{SemanticName = "TEXCOORD".data, Format = .R32G32_FLOAT,       AlignedByteOffset = 8,  InputSlotClass = .VERTEX_DATA},
        .{SemanticName = "COLOR".data,    Format = .R32G32B32A32_FLOAT, AlignedByteOffset = 16, InputSlotClass = .VERTEX_DATA},
        .{SemanticName = "SHAPE".data,    Format = .R32G32B32A32_FLOAT, AlignedByteOffset = 32, InputSlotClass = .VERTEX_DATA},
        .{SemanticName = "KIND".data,     Format = .R32_FLOAT,          AlignedByteOffset = 48, InputSlotClass = .VERTEX_DATA},
    ];
    if !ov_ok(ID3D11Device_CreateInputLayout(device, layout.data, layout.count, OV_VS.data, xx OV_VS.count, *o.layout_il), "CreateInputLayout(overlay)")  return false;

    cb: D3D11_BUFFER_DESC;
    cb.ByteWidth = 16;
    cb.Usage = .DYNAMIC; cb.BindFlags = .CONSTANT_BUFFER; cb.CPUAccessFlags = .WRITE;
    if !ov_ok(ID3D11Device_CreateBuffer(device, *cb, null, *o.cb), "CreateBuffer(overlay)")  return false;

    rd: D3D11_RASTERIZER_DESC;
    rd.FillMode = .SOLID; rd.CullMode = .NONE;
    if !ov_ok(ID3D11Device_CreateRasterizerState(device, *rd, *o.raster), "CreateRasterizerState(overlay)")  return false;

    bd: D3D11_BLEND_DESC;
    t := *bd.RenderTarget[0];
    t.BlendEnable = .TRUE;
    t.RenderTargetWriteMask = cast(u8) D3D11_COLOR_WRITE_ENABLE.ALL;
    t.SrcBlend = .ONE; t.DestBlend = .INV_SRC_ALPHA; t.BlendOp = .ADD;
    t.SrcBlendAlpha = .ONE; t.DestBlendAlpha = .INV_SRC_ALPHA; t.BlendOpAlpha = .ADD;
    if !ov_ok(ID3D11Device_CreateBlendState(device, *bd, *o.blend), "CreateBlendState(overlay)")  return false;

    sd: D3D11_SAMPLER_DESC;
    sd.Filter = .MIN_MAG_MIP_POINT;   // glyphs are placed on whole pixels at their own size
    sd.AddressU = .CLAMP; sd.AddressV = .CLAMP; sd.AddressW = .CLAMP;
    sd.MaxLOD = 1000;
    if !ov_ok(ID3D11Device_CreateSamplerState(device, *sd, *o.sampler), "CreateSamplerState(overlay)")  return false;

    td: D3D11_TEXTURE2D_DESC;
    td.Width = OV_ATLAS; td.Height = OV_ATLAS;
    td.MipLevels = 1; td.ArraySize = 1;
    td.Format = .R8_UNORM;
    td.SampleDesc.Count = 1;
    td.Usage = .DEFAULT;
    td.BindFlags = .SHADER_RESOURCE;
    if !ov_ok(ID3D11Device_CreateTexture2D(device, *td, null, *o.atlas_tex), "CreateTexture2D(overlay)")  return false;
    if !ov_ok(ID3D11Device_CreateShaderResourceView(device, o.atlas_tex, null, *o.atlas_srv), "CreateShaderResourceView(overlay)")  return false;
    o.atlas = NewArray(OV_ATLAS * OV_ATLAS, u8);
    ov_atlas_reset();

    // The fonts, private to this process.
    for OV_FONT_FILES {
        count: u32;
        if !ov_add_font(it.data, cast(u32) it.count, null, *count)  { print("Couldn't load the settings page's font\n"); return false; }
    }
    o.dc = ov_create_dc(null);
    if !o.dc  return false;
    o.ready = true;
    return true;
}

// Draw the page and the notification over the back buffer.
overlay_draw :: (ctx: *ID3D11DeviceContext, rtv: *ID3D11RenderTargetView, width: s32, height: s32) {
    o := *overlay;
    if !o.ready || width <= 0 || height <= 0  return;
    now := seconds_since_init();
    toast := !o.open && o.toast_title.count && now - o.toast_start < OV_TOAST_TIME;
    fast := ifx o.open then 0 else runtime.screen.fast;
    if !o.open && !toast && !fast  return;

    if o.open && game_menu_hooks.draw {
        game_menu_hooks.draw(o.device, ctx, rtv, width, height);
        return;
    }
    o.scale = clamp(cast(float) height / 720.0, 0.75, 3.0);
    array_reset_keeping_memory(*o.verts);
    if o.open  ov_build_paused(cast(float) width, cast(float) height);
    if toast   ov_build_toast(cast(float) width, now - o.toast_start);
    if fast    ov_build_fast(cast(float) width, fast);
    if !o.verts.count  return;

    if o.atlas_dirty {
        ID3D11DeviceContext_UpdateSubresource(ctx, o.atlas_tex, 0, null, o.atlas.data, OV_ATLAS, 0);
        o.atlas_dirty = false;
    }
    if o.verts.count > o.vb_capacity {
        if o.vb { IUnknown_Release(o.vb); o.vb = null; }
        o.vb_capacity = max(o.verts.count * 2, 4096);
        bd: D3D11_BUFFER_DESC;
        bd.ByteWidth = cast(u32) (o.vb_capacity * size_of(Ov_Vertex));
        bd.Usage = .DYNAMIC; bd.BindFlags = .VERTEX_BUFFER; bd.CPUAccessFlags = .WRITE;
        if !ov_ok(ID3D11Device_CreateBuffer(o.device, *bd, null, *o.vb), "CreateBuffer(overlay vertices)") { o.vb_capacity = 0; return; }
    }
    mapped: D3D11_MAPPED_SUBRESOURCE;
    if FAILED(ID3D11DeviceContext_Map(ctx, o.vb, 0, .WRITE_DISCARD, 0, *mapped))  return;
    memcpy(mapped.pData, o.verts.data, o.verts.count * size_of(Ov_Vertex));
    ID3D11DeviceContext_Unmap(ctx, o.vb, 0);
    if FAILED(ID3D11DeviceContext_Map(ctx, o.cb, 0, .WRITE_DISCARD, 0, *mapped))  return;
    screen := float32.[cast(float32) width, cast(float32) height, 0, 0];
    memcpy(mapped.pData, screen.data, 16);
    ID3D11DeviceContext_Unmap(ctx, o.cb, 0);

    vp := D3D11_VIEWPORT.{0, 0, cast(float32) width, cast(float32) height, 0, 1};
    ID3D11DeviceContext_RSSetViewports(ctx, 1, *vp);
    ID3D11DeviceContext_RSSetState(ctx, o.raster);
    ID3D11DeviceContext_OMSetRenderTargets(ctx, 1, *rtv, null);
    ID3D11DeviceContext_OMSetBlendState(ctx, o.blend, null, 0xFFFF_FFFF);
    ID3D11DeviceContext_IASetPrimitiveTopology(ctx, .TRIANGLELIST);
    ID3D11DeviceContext_IASetInputLayout(ctx, o.layout_il);
    stride: u32 = size_of(Ov_Vertex); offset: u32 = 0;
    ID3D11DeviceContext_IASetVertexBuffers(ctx, 0, 1, *o.vb, *stride, *offset);
    ID3D11DeviceContext_VSSetShader(ctx, o.vs, null, 0);
    ID3D11DeviceContext_VSSetConstantBuffers(ctx, 0, 1, *o.cb);
    ID3D11DeviceContext_PSSetShader(ctx, o.ps, null, 0);
    ID3D11DeviceContext_PSSetShaderResources(ctx, 0, 1, *o.atlas_srv);
    ID3D11DeviceContext_PSSetSamplers(ctx, 0, 1, *o.sampler);
    ID3D11DeviceContext_Draw(ctx, cast(u32) o.verts.count, 0);
    none: *ID3D11ShaderResourceView;
    ID3D11DeviceContext_PSSetShaderResources(ctx, 0, 1, *none);
    ID3D11DeviceContext_OMSetBlendState(ctx, null, null, 0xFFFF_FFFF);
    ID3D11DeviceContext_RSSetState(ctx, null);
    ID3D11DeviceContext_IASetInputLayout(ctx, null);
}

#scope_file

OV_VS :: #run,host -> string {   // on the compiling machine, so a cross-compile works
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../../native/.build/gen/overlay_vs.cso", #filepath));
    assert(ok, "Missing overlay_vs.cso (built by native/build.jai)");
    return data;
};
OV_PS :: #run,host -> string {   // on the compiling machine, so a cross-compile works
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../../native/.build/gen/overlay_ps.cso", #filepath));
    assert(ok, "Missing overlay_ps.cso (built by native/build.jai)");
    return data;
};
OV_FONT_FILES :: #run,host -> [3] string {   // on the compiling machine, so a cross-compile works
    #import "Basic"; #import "File";
    result: [3] string;
    for string.["Regular", "Bold", "ExtraBold"] {
        path := tprint("%/../../../app/assets/fonts/MPLUSRounded1c-%.subset.ttf", #filepath, it);
        data, ok := read_entire_file(path);
        assert(ok, "Missing %", path);
        result[it_index] = data;
    }
    return result;
};


OV_ATLAS :: 1024;
OV_TOAST_TIME :: 2.2;   // seconds a notification stays

Ov_Font :: enum u8 { REGULAR; BOLD; EXTRABOLD; }
OV_FONT_FACES   :: string.["Rounded Mplus 1c", "Rounded Mplus 1c", "Rounded Mplus 1c ExtraBold"];
OV_FONT_WEIGHTS :: s32.[400, 700, 800];

Ov_Vertex :: struct {
    pos:   [2] float32;
    uv:    [2] float32;
    color: [4] float32;
    shape: [4] float32;
    kind:  float32;
}

Ov_Glyph :: struct {
    x, y, w, h: s32;        // in the atlas
    left, top:  s32;        // from the pen position on the baseline (top is up)
    advance:    s32;
}

Ov_Face :: struct {
    hfont:  *void;
    ascent: s32;
    height: s32;
}

Ov_Rect :: struct { x, y, w, h: float; }

Overlay :: struct {
    ready:      bool;
    device:     *ID3D11Device;
    vs:         *ID3D11VertexShader;
    ps:         *ID3D11PixelShader;
    layout_il:  *ID3D11InputLayout;
    cb, vb:     *ID3D11Buffer;
    vb_capacity: s64;
    raster:     *ID3D11RasterizerState;
    blend:      *ID3D11BlendState;
    sampler:    *ID3D11SamplerState;
    atlas_tex:  *ID3D11Texture2D;
    atlas_srv:  *ID3D11ShaderResourceView;
    atlas:      [] u8;           // the atlas's pixels (coverage), uploaded when dirty
    atlas_dirty: bool;
    shelf_x, shelf_y, shelf_h: s32;
    glyphs:     Table(u64, Ov_Glyph);    // (font, size, code point)
    faces:      Table(u64, Ov_Face);     // (font, size)
    dc:         *void;
    verts:      [..] Ov_Vertex;
    scale:      float;

    open:       bool;
    pad_last:   u16;

    toast_title, toast_value: string;
    toast_start: float64;
}
overlay: Overlay;

// The palette: the launcher's (app/src/ui/theme.jai).
ov_rgb :: (hex: u32, a: float = 1) -> [4] float32 {
    return .[cast(float32) ((hex >> 16) & 0xFF) / 255, cast(float32) ((hex >> 8) & 0xFF) / 255, cast(float32) (hex & 0xFF) / 255, a];
}
NAVY   :: 0x1F2B4D;
CREAM  :: 0xFFF8E6;
PETAL  :: 0xFFB3C9;

ov_ok :: (hr: HRESULT, what: string) -> bool {
    if SUCCEEDED(hr)  return true;
    print("% failed: 0x%\n", what, formatInt(cast,no_check(u32) hr, base = 16));
    return false;
}

// --- Text -------------------------------------------------------------------

gdi32_ov :: #system_library "gdi32";
Ov_Fixed :: struct { fract: u16; value: s16; }
Ov_Mat2 :: struct { m11, m12, m21, m22: Ov_Fixed; }
Ov_Glyph_Metrics :: struct { black_x, black_y: u32; origin_x, origin_y: s32; inc_x, inc_y: s16; }
Ov_Text_Metric :: struct {
    height, ascent, descent, internal_leading, external_leading, ave_width, max_width, weight, overhang, aspect_x, aspect_y: s32;
    first, last, default_char, break_char: u16;
    italic, underlined, struck_out, pitch_family, charset: u8;
}
ov_create_dc :: (hdc: *void) -> *void #foreign gdi32_ov "CreateCompatibleDC";
ov_create_font :: (height: s32, width: s32, escapement: s32, orientation: s32, weight: s32, italic: u32, underline: u32, strike_out: u32,
                   charset: u32, out_precision: u32, clip_precision: u32, quality: u32, pitch_family: u32, face: *u16) -> *void #foreign gdi32_ov "CreateFontW";
ov_select :: (hdc: *void, obj: *void) -> *void #foreign gdi32_ov "SelectObject";
ov_glyph_outline :: (hdc: *void, ch: u32, format: u32, gm: *Ov_Glyph_Metrics, size: u32, buffer: *void, mat: *Ov_Mat2) -> u32 #foreign gdi32_ov "GetGlyphOutlineW";
ov_text_metrics :: (hdc: *void, tm: *Ov_Text_Metric) -> s32 #foreign gdi32_ov "GetTextMetricsW";
ov_add_font :: (data: *void, size: u32, reserved: *void, count: *u32) -> *void #foreign gdi32_ov "AddFontMemResourceEx";

GGO_METRICS :: 0;
GGO_GRAY8_BITMAP :: 6;
GDI_ERROR :: 0xFFFF_FFFF;

ov_atlas_reset :: () {
    o := *overlay;
    memset(o.atlas.data, 0, o.atlas.count);
    // A white texel at (0, 0) isn't needed: rectangles don't sample.
    o.shelf_x, o.shelf_y, o.shelf_h = 1, 1, 0;
    table_reset(*o.glyphs);
    o.atlas_dirty = true;
}

ov_face :: (font: Ov_Font, size: s32) -> Ov_Face {
    o := *overlay;
    key := ((cast(u64) font) << 32) | cast(u64) size;
    found, f := table_find(*o.faces, key);
    if found  return f;
    f.hfont = ov_create_font(-size, 0, 0, 0, OV_FONT_WEIGHTS[font], 0, 0, 0, 1 /* DEFAULT_CHARSET */, 7 /* OUT_TT_ONLY_PRECIS */, 0,
                             4 /* ANTIALIASED_QUALITY */, 0, utf8_to_wide(OV_FONT_FACES[font],, temp));
    ov_select(o.dc, f.hfont);
    tm: Ov_Text_Metric;
    ov_text_metrics(o.dc, *tm);
    f.ascent = tm.ascent;
    f.height = tm.height;
    table_set(*o.faces, key, f);
    return f;
}

ov_glyph :: (font: Ov_Font, size: s32, cp: u32) -> Ov_Glyph {
    o := *overlay;
    key := ((cast(u64) font) << 56) | ((cast(u64) size) << 32) | cast(u64) cp;
    found, g := table_find(*o.glyphs, key);
    if found  return g;
    face := ov_face(font, size);
    ov_select(o.dc, face.hfont);
    mat := Ov_Mat2.{m11 = .{0, 1}, m22 = .{0, 1}};
    gm: Ov_Glyph_Metrics;
    need := ov_glyph_outline(o.dc, cp, GGO_GRAY8_BITMAP, *gm, 0, null, *mat);
    if need == GDI_ERROR {
        if ov_glyph_outline(o.dc, cp, GGO_METRICS, *gm, 0, null, *mat) == GDI_ERROR  gm.inc_x = cast(s16) (size / 3);
        need = 0;
    }
    g.advance = gm.inc_x;
    if need > 0 && gm.black_x > 0 && gm.black_y > 0 {
        buffer := NewArray(need, u8,, temp);
        ov_glyph_outline(o.dc, cp, GGO_GRAY8_BITMAP, *gm, need, buffer.data, *mat);
        w := cast(s32) gm.black_x; h := cast(s32) gm.black_y;
        pitch := (w + 3) & ~3;
        if o.shelf_x + w + 1 > OV_ATLAS { o.shelf_x = 1; o.shelf_y += o.shelf_h + 1; o.shelf_h = 0; }
        if o.shelf_y + h + 1 > OV_ATLAS {
            ov_atlas_reset();   // full: start again (this frame's earlier glyphs are drawn again next frame)
        }
        g.x, g.y, g.w, g.h = o.shelf_x, o.shelf_y, w, h;
        g.left, g.top = gm.origin_x, gm.origin_y;
        for row: 0..h - 1  for col: 0..w - 1 {
            v := cast(s32) buffer[row * pitch + col];   // 0..64
            o.atlas[(g.y + row) * OV_ATLAS + g.x + col] = cast(u8) min(255, v * 255 / 64);
        }
        o.shelf_x += w + 1;
        o.shelf_h = max(o.shelf_h, h);
        o.atlas_dirty = true;
    }
    table_set(*o.glyphs, key, g);
    return g;
}

ov_decode :: (s: *string) -> u32 {
    b0 := cast(u32) s.*[0];
    n := 1;
    cp := b0;
    if b0 >= 0xF0 && s.count >= 4      { cp = ((b0 & 0x07) << 18) | ((cast(u32) s.*[1] & 0x3F) << 12) | ((cast(u32) s.*[2] & 0x3F) << 6) | (cast(u32) s.*[3] & 0x3F); n = 4; }
    else if b0 >= 0xE0 && s.count >= 3 { cp = ((b0 & 0x0F) << 12) | ((cast(u32) s.*[1] & 0x3F) << 6) | (cast(u32) s.*[2] & 0x3F); n = 3; }
    else if b0 >= 0xC0 && s.count >= 2 { cp = ((b0 & 0x1F) << 6) | (cast(u32) s.*[1] & 0x3F); n = 2; }
    advance(s, n);
    return cp;
}

ov_px :: (logical: float) -> s32 { return cast(s32) (logical * overlay.scale + 0.5); }

ov_text_width :: (font: Ov_Font, size: float, text: string) -> float {
    px := ov_px(size);
    w: s32;
    t := text;
    while t.count  w += ov_glyph(font, px, ov_decode(*t)).advance;
    return cast(float) w;
}

// Text from x on the baseline y (window pixels); returns its width.
ov_text :: (font: Ov_Font, size: float, x: float, y: float, text: string, color: [4] float32) -> float {
    px := ov_px(size);
    pen := cast(s32) (x + 0.5);
    base := cast(s32) (y + 0.5);
    t := text;
    while t.count {
        g := ov_glyph(font, px, ov_decode(*t));
        if g.w {
            x0 := cast(float) (pen + g.left); y0 := cast(float) (base - g.top);
            u0 := cast(float) g.x / OV_ATLAS; v0 := cast(float) g.y / OV_ATLAS;
            u1 := cast(float) (g.x + g.w) / OV_ATLAS; v1 := cast(float) (g.y + g.h) / OV_ATLAS;
            ov_quad(x0, y0, x0 + g.w, y0 + g.h, u0, v0, u1, v1, color, .[0, 0, 0, 0], 1);
        }
        pen += g.advance;
    }
    return cast(float) pen - x;
}

// --- Shapes -------------------------------------------------------------------

ov_vertex :: (x: float, y: float, u: float, v: float, color: [4] float32, shape: [4] float32, kind: float) {
    vtx := array_add(*overlay.verts);
    vtx.pos = .[x, y]; vtx.uv = .[u, v]; vtx.color = color; vtx.shape = shape; vtx.kind = kind;
}

ov_quad :: (x0: float, y0: float, x1: float, y1: float, u0: float, v0: float, u1: float, v1: float, color: [4] float32, shape: [4] float32, kind: float) {
    ov_vertex(x0, y0, u0, v0, color, shape, kind);
    ov_vertex(x1, y0, u1, v0, color, shape, kind);
    ov_vertex(x0, y1, u0, v1, color, shape, kind);
    ov_vertex(x1, y0, u1, v0, color, shape, kind);
    ov_vertex(x1, y1, u1, v1, color, shape, kind);
    ov_vertex(x0, y1, u0, v1, color, shape, kind);
}

// A rounded rectangle (window pixels); soft > 1 blurs its edge (a shadow).
ov_rect :: (r: Ov_Rect, color: [4] float32, radius: float = 0, soft: float = 1) {
    m := soft;
    hw := r.w / 2; hh := r.h / 2;
    shape := float32.[hw, hh, min(radius, min(hw, hh)), soft];
    ov_quad(r.x - m, r.y - m, r.x + r.w + m, r.y + r.h + m, -hw - m, -hh - m, hw + m, hh + m, color, shape, 0);
}

// --- tkn's "Paused" card --------------------------------------------------

ov_build_paused :: (width: float, height: float) {
    s := overlay.scale;
    ov_rect(.{0, 0, width, height}, ov_rgb(0x000000, 0.55));   // the game, dimmed
    w := 360 * s; h := 150 * s;
    x := (width - w) / 2; y := (height - h) / 2;
    ov_rect(.{x, y + 8 * s, w, h}, ov_rgb(0x000000, 0.4), 18 * s, 24 * s);
    ov_rect(.{x, y, w, h}, ov_rgb(NAVY, 0.96), 18 * s);
    title := "Paused";
    ov_text(.EXTRABOLD, 28, x + (w - ov_text_width(.EXTRABOLD, 28, title)) / 2, y + 58 * s, title, ov_rgb(CREAM));
    keys := "Esc  Back to the game      Q  Quit";
    ov_text(.REGULAR, 15, x + (w - ov_text_width(.REGULAR, 15, keys)) / 2, y + 108 * s, keys, ov_rgb(CREAM, 0.7));
}

// Fast-forward's badge, at the top right while it runs: "▶▶ 3×".
ov_build_fast :: (width: float, speed: s32) {
    s := overlay.scale;
    text := ifx speed > 0 then tprint("▶▶ %×", speed) else "▶▶ Max";
    tw := ov_text_width(.BOLD, 16, text);
    pad := 14 * s;
    w := tw + pad * 2;
    h := 34 * s;
    x := width - w - 16 * s;
    y := 16 * s;
    ov_rect(.{x, y + 3 * s, w, h}, ov_rgb(0x000000, 0.3), h / 2, 10 * s);
    ov_rect(.{x, y, w, h}, ov_rgb(NAVY, 0.85), h / 2);
    ov_text(.BOLD, 16, x + pad, y + h / 2 + 6 * s, text, ov_rgb(CREAM));
}

// The notification: a pill at the top, faded in and out.
ov_build_toast :: (width: float, age: float64) {
    o := *overlay;
    s := o.scale;
    fade := cast(float) min(age / 0.15, (OV_TOAST_TIME - age) / 0.35, 1.0);
    fade = clamp(fade, 0, 1);
    title_w := ov_text_width(.REGULAR, 16, o.toast_title);
    value_w := ov_text_width(.BOLD, 18, o.toast_value);
    gap := 14 * s;
    pad := 22 * s;
    dot := 16 * s;   // room for the dot before the title
    w := pad * 2 + dot + title_w + gap + value_w;
    h := 44 * s;
    x := (width - w) / 2;
    y := 20 * s - (1 - fade) * 8 * s;
    ov_rect(.{x, y + 4 * s, w, h}, ov_rgb(0x000000, 0.35 * fade), h / 2, 14 * s);
    ov_rect(.{x, y, w, h}, ov_rgb(NAVY, 0.92 * fade), h / 2);
    ov_rect(.{x + pad, y + h / 2 - 4 * s, 8 * s, 8 * s}, ov_rgb(PETAL, fade), 4 * s);   // a petal-pink dot
    baseline := y + h / 2 + 6 * s;
    ov_text(.REGULAR, 16, x + pad + dot, baseline, o.toast_title, ov_rgb(CREAM, 0.70 * fade));
    ov_text(.BOLD, 18, x + pad + dot + title_w + gap, baseline, o.toast_value, ov_rgb(CREAM, fade));
}
