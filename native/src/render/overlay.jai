// The settings page and on-screen notifications, drawn over the game by
// the presenter (present_d3d11.jai, overlay_draw) at the window's own
// resolution, after the picture and the CRT display: they never touch the
// frame, screenshots or VRAM.
//
// Esc opens the settings page and pauses the game (runtime_frame_hook
// waits between frames while it's open); Esc, X or "Back to game" closes
// it. Keys, the mouse and the gamepads work in it. game_notify shows a
// short notification at the top of the window ("TV  Trinitron, S-Video"),
// for any setting changed outside the page (the function keys) or anything
// else worth a word (F10's screenshot).
//
// Text: the launcher's font (M PLUS Rounded 1c, app/assets/fonts, SIL OFL),
// embedded, registered privately with GDI and rasterized by
// GetGlyphOutline at the exact pixel size into a glyph atlas, so it's sharp
// at any window size and needs nothing at build time but the shaders.
// Main (window) thread only.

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
    o.selected = 0;
    o.pad_last = 0xFFFF;   // a button already held doesn't count
    input_release_all();
    runtime.screen.menu_open = true;
}

overlay_close_menu :: () {
    o := *overlay;
    if !o.open  return;
    o.open = false;
    input_release_all();   // the key that closed it doesn't reach the game
    runtime.screen.menu_open = false;
}

// A key (WM_KEYDOWN). True when the overlay took it: Esc, and every key
// while the page is open.
overlay_key :: (vk: u32, repeat: bool) -> bool {
    o := *overlay;
    if !o.open {
        if vk == 0x1B /* Esc */ && !repeat { overlay_open_menu(); return true; }
        return false;
    }
    // Other keys bound to the pad's buttons work as they do on a pad.
    FIXED :: u32.[0x26, 0x28, 0x25, 0x27, 0x0D, 0x20, 0x43, 0x1B, 0x08, 0x58];
    bound := ifx array_find(FIXED, vk) then cast(u16) 0 else key_buttons(vk);
    if bound & PAD_UP     { ov_move(-1); return true; }
    if bound & PAD_DOWN   { ov_move(1); return true; }
    if bound & PAD_LEFT   { ov_change(o.selected, -1); return true; }
    if bound & PAD_RIGHT  { ov_change(o.selected, 1); return true; }
    if bound & PAD_CIRCLE { if !repeat  ov_activate(o.selected); return true; }
    if bound & (PAD_CROSS | PAD_START) { if !repeat  overlay_close_menu(); return true; }
    if vk == {
      case 0x26; ov_move(-1);                          // Up
      case 0x28; ov_move(1);                           // Down
      case 0x25; ov_change(o.selected, -1);            // Left
      case 0x27; ov_change(o.selected, 1);             // Right
      case 0x0D; #through;                             // Enter
      case 0x20; #through;                             // Space
      case 0x43; if !repeat  ov_activate(o.selected);  // C (Circle)
      case 0x1B; #through;                             // Esc
      case 0x08; #through;                             // Backspace
      case 0x58; if !repeat  overlay_close_menu();     // X (Cross)
    }
    return true;
}

// The mouse (window pixels). True when the overlay took the click.
overlay_mouse_move :: (x: s32, y: s32) {
    o := *overlay;
    if !o.open  return;
    item := ov_hit(x, y);
    if item >= 0  o.selected = item;
}

overlay_click :: (x: s32, y: s32) -> bool {
    o := *overlay;
    if !o.open  return false;
    item := ov_hit(x, y);    if item < 0 {
        r := o.layout.panel;
        if !ov_inside(r, x, y)  overlay_close_menu();   // a click beside the page closes it
        return true;
    }
    o.selected = item;
    if ov_is_setting(item) {
        r := o.layout.items[item];
        ov_change(item, ifx cast(float) x < r.x + r.w * 0.55 then -1 else 1);   // the left arrow's side goes back
    } else {
        ov_activate(item);
    }
    return true;
}

// The gamepads, while the page is open and the game is paused (runtime_play
// polls them then): D-pad, Circle selects, Cross or Start closes.
overlay_pad :: (buttons: u16) {
    o := *overlay;
    if !o.open  return;
    pressed := buttons & ~o.pad_last;
    o.pad_last = buttons;
    if pressed & PAD_UP     ov_move(-1);
    if pressed & PAD_DOWN   ov_move(1);
    if pressed & PAD_LEFT   ov_change(o.selected, -1);
    if pressed & PAD_RIGHT  ov_change(o.selected, 1);
    if pressed & PAD_CIRCLE ov_activate(o.selected);
    if pressed & (PAD_CROSS | PAD_START)  overlay_close_menu();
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
    if !o.open && !toast  return;

    o.scale = clamp(cast(float) height / 720.0, 0.75, 3.0);
    array_reset_keeping_memory(*o.verts);
    if o.open  ov_build_page(cast(float) width, cast(float) height);
    if toast   ov_build_toast(cast(float) width, now - o.toast_start);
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

OV_VS :: #run ov_read("native/.build/gen/overlay_vs.cso");
OV_PS :: #run ov_read("native/.build/gen/overlay_ps.cso");
OV_FONT_FILES :: string.[
    #run ov_read("app/assets/fonts/MPLUSRounded1c-Regular.subset.ttf"),
    #run ov_read("app/assets/fonts/MPLUSRounded1c-Bold.subset.ttf"),
    #run ov_read("app/assets/fonts/MPLUSRounded1c-ExtraBold.subset.ttf"),
];

ov_read :: (path_from_root: string) -> string {
    path := tprint("%/../../../%", #filepath, path_from_root);
    data, ok := read_entire_file(path);
    assert(ok, "Missing % (the shaders are built by native/build.jai)", path);
    return data;
}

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

Ov_Item :: enum s32 { TV; WHITE; CURVATURE; FULLSCREEN; BACK; QUIT; }
OV_ITEMS :: 6;

Ov_Layout :: struct {
    panel: Ov_Rect;
    items: [OV_ITEMS] Ov_Rect;
}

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
    selected:   s64;
    pad_last:   u16;
    layout:     Ov_Layout;       // the last drawn page, for the mouse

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
PINK   :: 0xD9467C;

ov_ok :: (hr: HRESULT, what: string) -> bool {
    if SUCCEEDED(hr)  return true;
    print("% failed: 0x%\n", what, formatInt(cast,no_check(u32) hr, base = 16));
    return false;
}

ov_inside :: (r: Ov_Rect, x: s32, y: s32) -> bool {
    fx := cast(float) x; fy := cast(float) y;
    return fx >= r.x && fx < r.x + r.w && fy >= r.y && fy < r.y + r.h;
}

ov_hit :: (x: s32, y: s32) -> s64 {
    for overlay.layout.items  if it.w > 0 && ov_inside(it, x, y)  return it_index;
    return -1;
}

ov_is_setting :: (item: s64) -> bool { return item <= cast(s64) Ov_Item.FULLSCREEN; }

ov_move :: (dir: s64) {
    o := *overlay;
    o.selected = (o.selected + dir + OV_ITEMS) % OV_ITEMS;
}

// Left/right on a setting changes it; on the buttons it moves between them.
ov_change :: (item: s64, dir: s64) {
    if item == {
      case xx Ov_Item.TV;
        n := CRT_PRESET_NAMES.count;
        crt_set_preset(cast(Crt_Preset) ((cast(s64) crt_preset + dir + n) % n));
      case xx Ov_Item.WHITE;
        n := CRT_WHITE_NAMES.count;
        crt_set_white(cast(Crt_White) ((cast(s64) crt_white + dir + n) % n));
      case xx Ov_Item.CURVATURE;
        crt_set_curvature(!crt_curvature);
      case xx Ov_Item.FULLSCREEN;
        toggle_fullscreen();   // saves it
        return;
      case;
        overlay.selected = ifx item == xx Ov_Item.BACK then cast(s64) Ov_Item.QUIT else cast(s64) Ov_Item.BACK;
        return;
    }
    game_settings_save();   // kept for the next start (--settings)
}

ov_activate :: (item: s64) {
    if item == {
      case xx Ov_Item.BACK; overlay_close_menu();
      case xx Ov_Item.QUIT; runtime.screen.quit = true;
      case;                 ov_change(item, 1);
    }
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

// Text wrapped at spaces to max_width, line_height apart.
ov_text_wrapped :: (font: Ov_Font, size: float, x: float, y: float, max_width: float, line_height: float, text: string, color: [4] float32) {
    rest := text;
    line_y := y;
    while rest.count {
        // The longest run of whole words that fits (at least one word).
        end := rest.count;
        if ov_text_width(font, size, rest) > max_width {
            end = 0;
            for i: 1..rest.count - 1 {
                if rest[i] != #char " "  continue;
                if ov_text_width(font, size, slice(rest, 0, i)) > max_width  break;
                end = i;
            }
            if end == 0 {   // one long word
                end = find_index_from_left(rest, #char " ");
                if end < 0  end = rest.count;
            }
        }
        ov_text(font, size, x, line_y, slice(rest, 0, end), color);
        rest = slice(rest, end, rest.count - end);
        while rest.count && rest[0] == #char " "  advance(*rest, 1);
        line_y += line_height;
    }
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

ov_triangle :: (ax: float, ay: float, bx: float, by: float, cx: float, cy: float, color: [4] float32) {
    zero: [4] float32;
    ov_vertex(ax, ay, 0, 0, color, zero, 2);
    ov_vertex(bx, by, 0, 0, color, zero, 2);
    ov_vertex(cx, cy, 0, 0, color, zero, 2);
}

ov_arrow :: (cx: float, cy: float, size: float, right: bool, color: [4] float32) {
    h := size / 2; w := size * 0.45;
    if right  ov_triangle(cx - w / 2, cy - h, cx + w / 2, cy, cx - w / 2, cy + h, color);
    else      ov_triangle(cx + w / 2, cy - h, cx - w / 2, cy, cx + w / 2, cy + h, color);
}

// --- The settings page -------------------------------------------------------

ov_item_label :: (item: Ov_Item) -> string {
    if item == {
      case .TV;        return "TV";
      case .WHITE;     return "Colour temperature";
      case .CURVATURE; return "Screen curvature";
      case .FULLSCREEN; return "Fullscreen";
      case .BACK;      return "Back to game";
    }
    return "Quit game";
}

ov_item_value :: (item: Ov_Item) -> string {
    if item == {
      case .TV;        return CRT_PRESET_TITLES[cast(s64) crt_preset];
      case .WHITE;     return crt_white_title(crt_white);
      case .CURVATURE; return ifx crt_curvature then "On" else "Off";
      case .FULLSCREEN; return ifx game_window.fullscreen then "On" else "Off";
    }
    return "";
}

ov_item_about :: (item: Ov_Item) -> string {
    if item == {
      case .TV;        return CRT_PRESET_ABOUT[cast(s64) crt_preset];
      case .WHITE;     return "How white looks. Japanese sets were a cool 9300K; 6500K is warm.";
      case .CURVATURE; return "The curve of the tube's glass.";
      case .FULLSCREEN; return "The whole screen, or a window. F11 or Alt+Enter switch too; the game starts the same way next time.";
      case .BACK;      return "Carry on playing.";
    }
    return "Close the game.";
}

ov_build_page :: (width: float, height: float) {
    o := *overlay;
    s := o.scale;
    cream := ov_rgb(CREAM);
    soft  := ov_rgb(CREAM, 0.66);
    faint := ov_rgb(CREAM, 0.10);
    petal := ov_rgb(PETAL);

    ov_rect(.{0, 0, width, height}, ov_rgb(0x000000, 0.55));   // the game, dimmed

    pad := 30 * s;
    row_h := 52 * s;
    panel_w := min(640 * s, width - 32 * s);
    header_h := 78 * s;
    section_h := 34 * s;
    about_h := 62 * s;   // two lines
    buttons_h := 56 * s;
    footer_h := 46 * s;
    panel_h := header_h + 2 * section_h + 4 * row_h + about_h + 18 * s + buttons_h + footer_h;
    px := (width - panel_w) / 2;
    py := max(16 * s, (height - panel_h) / 2);
    panel := Ov_Rect.{px, py, panel_w, panel_h};
    o.layout.panel = panel;

    ov_rect(.{px, py + 10 * s, panel_w, panel_h}, ov_rgb(0x000000, 0.45), 24 * s, 28 * s);   // shadow
    ov_rect(panel, ov_rgb(PETAL, 0.55), 22 * s);                                             // border
    ov_rect(.{px + 2 * s, py + 2 * s, panel_w - 4 * s, panel_h - 4 * s}, ov_rgb(NAVY, 0.97), 20 * s);

    // Header.
    ov_text(.EXTRABOLD, 30, px + pad, py + 50 * s, "Settings", cream);
    hint := "Game paused";
    ov_text(.REGULAR, 15, px + panel_w - pad - ov_text_width(.REGULAR, 15, hint), py + 47 * s, hint, soft);

    // The TV section.
    y := py + header_h;
    ov_text(.BOLD, 15, px + pad, y + 18 * s, "TV", petal);
    ov_rect(.{px + pad + 30 * s, y + 12 * s, panel_w - 2 * pad - 30 * s, 1 * s}, ov_rgb(PETAL, 0.30));
    y += section_h;
    for i: 0..3 {
        item := cast(Ov_Item) i;
        if item == .FULLSCREEN {   // the window's own section
            ov_text(.BOLD, 15, px + pad, y + 18 * s, "Window", petal);
            ww := ov_text_width(.BOLD, 15, "Window") + 10 * s;
            ov_rect(.{px + pad + ww, y + 12 * s, panel_w - 2 * pad - ww, 1 * s}, ov_rgb(PETAL, 0.30));
            y += section_h;
        }
        r := Ov_Rect.{px + pad * 0.5, y, panel_w - pad, row_h - 6 * s};
        o.layout.items[i] = r;
        selected := o.selected == i;
        if selected {
            ov_rect(r, ov_rgb(PETAL, 0.16), 12 * s);
            ov_rect(.{r.x, r.y + 10 * s, 4 * s, r.h - 20 * s}, petal, 2 * s);
        }
        dim := crt_preset == .OFF && (item == .WHITE || item == .CURVATURE);   // the colour and the curve need a TV
        label_color := ifx dim then ov_rgb(CREAM, 0.40) else cream;
        value_color := ifx dim then ov_rgb(CREAM, 0.40) else ifx selected then ov_rgb(0xFFFFFF) else soft;
        baseline := r.y + r.h / 2 + 7 * s;
        ov_text(.BOLD, 19, r.x + pad * 0.5 + 6 * s, baseline, ov_item_label(item), label_color);
        value := ov_item_value(item);
        vw := ov_text_width(.BOLD, 18, value);
        arrow := 12 * s;
        right_x := r.x + r.w - pad * 0.5 - arrow / 2;
        left_x := right_x - vw - 28 * s - arrow;
        arrow_color := ifx selected then petal else ov_rgb(PETAL, 0.45);
        ov_arrow(left_x, r.y + r.h / 2, arrow, false, arrow_color);
        ov_arrow(right_x, r.y + r.h / 2, arrow, true, arrow_color);
        ov_text(.BOLD, 18, left_x + arrow / 2 + 14 * s, baseline, value, value_color);
        y += row_h;
    }

    // What the selected item does.
    about := ov_item_about(cast(Ov_Item) o.selected);
    ov_text_wrapped(.REGULAR, 15, px + pad, y + 24 * s, panel_w - 2 * pad, 21 * s, about, soft);
    y += about_h;
    ov_rect(.{px + pad, y, panel_w - 2 * pad, 1 * s}, faint);
    y += 18 * s;

    // The buttons.
    gap := 14 * s;
    bw := (panel_w - 2 * pad - gap) / 2;
    for i: 4..5 {
        item := cast(Ov_Item) i;
        r := Ov_Rect.{px + pad + (i - 4) * (bw + gap), y, bw, buttons_h - 12 * s};
        o.layout.items[i] = r;
        selected := o.selected == i;
        label := ov_item_label(item);
        if selected  ov_rect(r, petal, r.h / 2);
        else         ov_rect(r, faint, r.h / 2);
        lw := ov_text_width(.BOLD, 18, label);
        ov_text(.BOLD, 18, r.x + (r.w - lw) / 2, r.y + r.h / 2 + 7 * s, label, ifx selected then ov_rgb(NAVY) else cream);
    }
    y += buttons_h;

    // Keys.
    keys := "↑↓ Choose    ←→ Change    Enter Select    Esc Back";
    kw := ov_text_width(.REGULAR, 14, keys);
    ov_text(.REGULAR, 14, px + (panel_w - kw) / 2, y + 26 * s, keys, ov_rgb(CREAM, 0.50));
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
