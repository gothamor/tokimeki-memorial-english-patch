// The overlay on Windows (overlay.jai): drawn with Direct3D 11
// (overlay.hlsl), text rasterized by GDI's GetGlyphOutline from the fonts
// registered privately (AddFontMemResourceEx), and the window's messages
// translated for it (game_window.jai calls overlay_message).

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
        event := Os_Event.{hwnd, msg, wparam, lparam};
        game_menu_hooks.message(*event);
        // Every mouse and key message is the window's (not the game's),
        // except Alt's own system keys, which Windows still handles.
        return msg != WM_SYSKEYDOWN_ && msg != 0x0105;
    }
    // tkn: the "Paused" card.
    if msg == WM_KEYDOWN_ {
        if lparam & (1 << 30)  return true;
        overlay_card_key(cast(u32) wparam);
        return true;
    }
    if msg == 0x0201 /* WM_LBUTTONDOWN */ { overlay_close_menu(); return true; }
    return msg != WM_SYSKEYDOWN_ && msg != 0x0105;
}

overlay_init :: (device: *ID3D11Device) -> bool {
    o := *overlay;
    g := *ov_gpu;
    g.device = device;
    if !ov_ok(ID3D11Device_CreateVertexShader(device, OV_VS.data, xx OV_VS.count, null, *g.vs), "CreateVertexShader(overlay)")  return false;
    if !ov_ok(ID3D11Device_CreatePixelShader(device, OV_PS.data, xx OV_PS.count, null, *g.ps), "CreatePixelShader(overlay)")  return false;
    layout := D3D11_INPUT_ELEMENT_DESC.[
        .{SemanticName = "POSITION".data, Format = .R32G32_FLOAT,       AlignedByteOffset = 0,  InputSlotClass = .VERTEX_DATA},
        .{SemanticName = "TEXCOORD".data, Format = .R32G32_FLOAT,       AlignedByteOffset = 8,  InputSlotClass = .VERTEX_DATA},
        .{SemanticName = "COLOR".data,    Format = .R32G32B32A32_FLOAT, AlignedByteOffset = 16, InputSlotClass = .VERTEX_DATA},
        .{SemanticName = "SHAPE".data,    Format = .R32G32B32A32_FLOAT, AlignedByteOffset = 32, InputSlotClass = .VERTEX_DATA},
        .{SemanticName = "KIND".data,     Format = .R32_FLOAT,          AlignedByteOffset = 48, InputSlotClass = .VERTEX_DATA},
    ];
    if !ov_ok(ID3D11Device_CreateInputLayout(device, layout.data, layout.count, OV_VS.data, xx OV_VS.count, *g.layout_il), "CreateInputLayout(overlay)")  return false;

    cb: D3D11_BUFFER_DESC;
    cb.ByteWidth = 16;
    cb.Usage = .DYNAMIC; cb.BindFlags = .CONSTANT_BUFFER; cb.CPUAccessFlags = .WRITE;
    if !ov_ok(ID3D11Device_CreateBuffer(device, *cb, null, *g.cb), "CreateBuffer(overlay)")  return false;

    rd: D3D11_RASTERIZER_DESC;
    rd.FillMode = .SOLID; rd.CullMode = .NONE;
    if !ov_ok(ID3D11Device_CreateRasterizerState(device, *rd, *g.raster), "CreateRasterizerState(overlay)")  return false;

    bd: D3D11_BLEND_DESC;
    t := *bd.RenderTarget[0];
    t.BlendEnable = .TRUE;
    t.RenderTargetWriteMask = cast(u8) D3D11_COLOR_WRITE_ENABLE.ALL;
    t.SrcBlend = .ONE; t.DestBlend = .INV_SRC_ALPHA; t.BlendOp = .ADD;
    t.SrcBlendAlpha = .ONE; t.DestBlendAlpha = .INV_SRC_ALPHA; t.BlendOpAlpha = .ADD;
    if !ov_ok(ID3D11Device_CreateBlendState(device, *bd, *g.blend), "CreateBlendState(overlay)")  return false;

    sd: D3D11_SAMPLER_DESC;
    sd.Filter = .MIN_MAG_MIP_POINT;   // glyphs are placed on whole pixels at their own size
    sd.AddressU = .CLAMP; sd.AddressV = .CLAMP; sd.AddressW = .CLAMP;
    sd.MaxLOD = 1000;
    if !ov_ok(ID3D11Device_CreateSamplerState(device, *sd, *g.sampler), "CreateSamplerState(overlay)")  return false;

    td: D3D11_TEXTURE2D_DESC;
    td.Width = OV_ATLAS; td.Height = OV_ATLAS;
    td.MipLevels = 1; td.ArraySize = 1;
    td.Format = .R8_UNORM;
    td.SampleDesc.Count = 1;
    td.Usage = .DEFAULT;
    td.BindFlags = .SHADER_RESOURCE;
    if !ov_ok(ID3D11Device_CreateTexture2D(device, *td, null, *g.atlas_tex), "CreateTexture2D(overlay)")  return false;
    if !ov_ok(ID3D11Device_CreateShaderResourceView(device, g.atlas_tex, null, *g.atlas_srv), "CreateShaderResourceView(overlay)")  return false;
    ov_atlas_reset();

    // The fonts, private to this process.
    for OV_FONT_FILES {
        count: u32;
        if !ov_add_font(it.data, cast(u32) it.count, null, *count)  { print("Couldn't load the settings page's font\n"); return false; }
    }
    g.dc = ov_create_dc(null);
    if !g.dc  return false;
    o.ready = true;
    return true;
}

// Draw the page and the notification over the back buffer.
overlay_draw :: (ctx: *ID3D11DeviceContext, rtv: *ID3D11RenderTargetView, width: s32, height: s32) {
    o := *overlay;
    g := *ov_gpu;
    if !o.ready || width <= 0 || height <= 0  return;
    if o.open && game_menu_hooks.draw {
        target := Overlay_Target.{g.device, ctx, rtv};
        game_menu_hooks.draw(*target, width, height);
        return;
    }
    if !overlay_build(width, height)  return;

    if o.atlas_dirty {
        ID3D11DeviceContext_UpdateSubresource(ctx, g.atlas_tex, 0, null, o.atlas.data, OV_ATLAS, 0);
        o.atlas_dirty = false;
    }
    if o.verts.count > g.vb_capacity {
        if g.vb { IUnknown_Release(g.vb); g.vb = null; }
        g.vb_capacity = max(o.verts.count * 2, 4096);
        bd: D3D11_BUFFER_DESC;
        bd.ByteWidth = cast(u32) (g.vb_capacity * size_of(Ov_Vertex));
        bd.Usage = .DYNAMIC; bd.BindFlags = .VERTEX_BUFFER; bd.CPUAccessFlags = .WRITE;
        if !ov_ok(ID3D11Device_CreateBuffer(g.device, *bd, null, *g.vb), "CreateBuffer(overlay vertices)") { g.vb_capacity = 0; return; }
    }
    mapped: D3D11_MAPPED_SUBRESOURCE;
    if FAILED(ID3D11DeviceContext_Map(ctx, g.vb, 0, .WRITE_DISCARD, 0, *mapped))  return;
    memcpy(mapped.pData, o.verts.data, o.verts.count * size_of(Ov_Vertex));
    ID3D11DeviceContext_Unmap(ctx, g.vb, 0);
    if FAILED(ID3D11DeviceContext_Map(ctx, g.cb, 0, .WRITE_DISCARD, 0, *mapped))  return;
    screen := float32.[cast(float32) width, cast(float32) height, 0, 0];
    memcpy(mapped.pData, screen.data, 16);
    ID3D11DeviceContext_Unmap(ctx, g.cb, 0);

    vp := D3D11_VIEWPORT.{0, 0, cast(float32) width, cast(float32) height, 0, 1};
    ID3D11DeviceContext_RSSetViewports(ctx, 1, *vp);
    ID3D11DeviceContext_RSSetState(ctx, g.raster);
    ID3D11DeviceContext_OMSetRenderTargets(ctx, 1, *rtv, null);
    ID3D11DeviceContext_OMSetBlendState(ctx, g.blend, null, 0xFFFF_FFFF);
    ID3D11DeviceContext_IASetPrimitiveTopology(ctx, .TRIANGLELIST);
    ID3D11DeviceContext_IASetInputLayout(ctx, g.layout_il);
    stride: u32 = size_of(Ov_Vertex); offset: u32 = 0;
    ID3D11DeviceContext_IASetVertexBuffers(ctx, 0, 1, *g.vb, *stride, *offset);
    ID3D11DeviceContext_VSSetShader(ctx, g.vs, null, 0);
    ID3D11DeviceContext_VSSetConstantBuffers(ctx, 0, 1, *g.cb);
    ID3D11DeviceContext_PSSetShader(ctx, g.ps, null, 0);
    ID3D11DeviceContext_PSSetShaderResources(ctx, 0, 1, *g.atlas_srv);
    ID3D11DeviceContext_PSSetSamplers(ctx, 0, 1, *g.sampler);
    ID3D11DeviceContext_Draw(ctx, cast(u32) o.verts.count, 0);
    none: *ID3D11ShaderResourceView;
    ID3D11DeviceContext_PSSetShaderResources(ctx, 0, 1, *none);
    ID3D11DeviceContext_OMSetBlendState(ctx, null, null, 0xFFFF_FFFF);
    ID3D11DeviceContext_RSSetState(ctx, null);
    ID3D11DeviceContext_IASetInputLayout(ctx, null);
}

#scope_file

ov_gpu: struct {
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
    dc:         *void;
    faces:      Table(u64, Ov_Face);     // (font, size)
};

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

OV_FONT_FACES   :: string.["Rounded Mplus 1c", "Rounded Mplus 1c", "Rounded Mplus 1c ExtraBold"];
OV_FONT_WEIGHTS :: s32.[400, 700, 800];

Ov_Face :: struct {
    hfont:  *void;
    ascent: s32;
    height: s32;
}

ov_ok :: (hr: HRESULT, what: string) -> bool {
    if SUCCEEDED(hr)  return true;
    print("% failed: 0x%\n", what, formatInt(cast,no_check(u32) hr, base = 16));
    return false;
}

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

ov_face :: (font: Ov_Font, size: s32) -> Ov_Face {
    g := *ov_gpu;
    key := ((cast(u64) font) << 32) | cast(u64) size;
    found, f := table_find(*g.faces, key);
    if found  return f;
    f.hfont = ov_create_font(-size, 0, 0, 0, OV_FONT_WEIGHTS[font], 0, 0, 0, 1 /* DEFAULT_CHARSET */, 7 /* OUT_TT_ONLY_PRECIS */, 0,
                             4 /* ANTIALIASED_QUALITY */, 0, utf8_to_wide(OV_FONT_FACES[font],, temp));
    ov_select(g.dc, f.hfont);
    tm: Ov_Text_Metric;
    ov_text_metrics(g.dc, *tm);
    f.ascent = tm.ascent;
    f.height = tm.height;
    table_set(*g.faces, key, f);
    return f;
}

// One glyph from GDI: its coverage (GetGlyphOutline's 0..64 scaled to
// 0..255) and metrics.
#scope_export
ov_raster_glyph :: (font: Ov_Font, size: s32, cp: u32) -> Ov_Raster {
    g := *ov_gpu;
    r: Ov_Raster;
    face := ov_face(font, size);
    ov_select(g.dc, face.hfont);
    mat := Ov_Mat2.{m11 = .{0, 1}, m22 = .{0, 1}};
    gm: Ov_Glyph_Metrics;
    need := ov_glyph_outline(g.dc, cp, GGO_GRAY8_BITMAP, *gm, 0, null, *mat);
    if need == GDI_ERROR {
        if ov_glyph_outline(g.dc, cp, GGO_METRICS, *gm, 0, null, *mat) == GDI_ERROR  gm.inc_x = cast(s16) (size / 3);
        need = 0;
    }
    r.advance = gm.inc_x;
    if need > 0 && gm.black_x > 0 && gm.black_y > 0 {
        buffer := NewArray(need, u8,, temp);
        ov_glyph_outline(g.dc, cp, GGO_GRAY8_BITMAP, *gm, need, buffer.data, *mat);
        w := cast(s32) gm.black_x; h := cast(s32) gm.black_y;
        pitch := (w + 3) & ~3;
        r.w, r.h = w, h;
        r.left, r.top = gm.origin_x, gm.origin_y;
        r.pixels = NewArray(w * h, u8,, temp);
        for row: 0..h - 1  for col: 0..w - 1 {
            v := cast(s32) buffer[row * pitch + col];   // 0..64
            r.pixels[row * w + col] = cast(u8) min(255, v * 255 / 64);
        }
    }
    return r;
}
