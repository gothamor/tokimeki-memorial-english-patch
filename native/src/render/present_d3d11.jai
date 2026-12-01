// The presenter (Direct3D 11).
//
// The game thread's CPU-rendered frame (the Authentic renderer, soft.jai),
// shown 4:3, letterboxed, with point sampling. F4 shows it through the CRT
// display (crt.hlsl), a presentation filter that never changes the frame
// itself. A Vulkan or Metal backend implements the same procedures.

#scope_file
VS_BYTECODE    :: #run read_gen_file("present_vs.cso");
PS_BYTECODE    :: #run read_gen_file("present_ps.cso");

read_gen_file :: (name: string) -> string {
    path := tprint("%/../../.build/gen/%", #filepath, name);
    data, ok := read_entire_file(path);
    assert(ok, "Missing % (built by native/build.jai)", path);
    return data;
}

Present_Constants :: struct { uv_scale: [2] float32; pad: [2] float32; }

device:       *ID3D11Device;
ctx:          *ID3D11DeviceContext;
swap_chain:   *IDXGISwapChain1;
rtv:          *ID3D11RenderTargetView;
vs:           *ID3D11VertexShader;
ps:           *ID3D11PixelShader;
texture:      *ID3D11Texture2D;
texture_view: *ID3D11ShaderResourceView;
point_sampler: *ID3D11SamplerState;
constants:    *ID3D11Buffer;
shown_serial: u64;
frame_w, frame_h: s32;
copy:         [] u32;

ok :: (hr: HRESULT, what: string) -> bool {
    if SUCCEEDED(hr)  return true;
    print("% failed: 0x%\n", what, formatInt(cast,no_check(u32) hr, base = 16));
    return false;
}

release :: (p: **$T) { if p.* { IUnknown_Release(p.*); p.* = null; } }

create_target :: () -> bool {
    back: *ID3D11Texture2D;
    if !ok(IDXGISwapChain_GetBuffer(swap_chain, 0, *uid(ID3D11Texture2D_UUID), xx *back), "GetBuffer")  return false;
    defer IUnknown_Release(back);
    return ok(ID3D11Device_CreateRenderTargetView(device, back, null, *rtv), "CreateRenderTargetView");
}

make_texture :: (w: s64, h: s64, format: DXGI_FORMAT, bind: D3D11_BIND_FLAG, tex: **ID3D11Texture2D, srv: **ID3D11ShaderResourceView = null, rt: **ID3D11RenderTargetView = null) -> bool {
    td: D3D11_TEXTURE2D_DESC;
    td.Width = cast(u32) w; td.Height = cast(u32) h;
    td.MipLevels = 1; td.ArraySize = 1;
    td.Format = format;
    td.SampleDesc.Count = 1;
    td.Usage = .DEFAULT;
    td.BindFlags = bind;
    if !ok(ID3D11Device_CreateTexture2D(device, *td, null, tex), "CreateTexture2D")  return false;
    if srv && !ok(ID3D11Device_CreateShaderResourceView(device, tex.*, null, srv), "CreateShaderResourceView")  return false;
    if rt && !ok(ID3D11Device_CreateRenderTargetView(device, tex.*, null, rt), "CreateRenderTargetView")  return false;
    return true;
}

// The CRT display (crt.hlsl; docs/native-port.md "CRT display"): a chain of
// full-target passes over the shown picture, then the screen pass into the
// back buffer. It only reads the frame: Authentic stays pixel-exact.
CRT_VS_BYTECODE :: #run read_gen_file("crt_vs.cso");
CRT_PS_SOURCE   :: #run read_gen_file("crt_source_ps.cso");
CRT_PS_SIGNAL   :: #run read_gen_file("crt_signal_ps.cso");
CRT_PS_ENCODE   :: #run read_gen_file("crt_encode_ps.cso");
CRT_PS_DECODE   :: #run read_gen_file("crt_decode_ps.cso");
CRT_PS_PHOSPHOR :: #run read_gen_file("crt_phosphor_ps.cso");
CRT_PS_BLUR_H   :: #run read_gen_file("crt_blur_h_ps.cso");
CRT_PS_BLUR_V   :: #run read_gen_file("crt_blur_v_ps.cso");
CRT_PS_HLINE    :: #run read_gen_file("crt_hline_ps.cso");
CRT_PS_SCREEN   :: #run read_gen_file("crt_screen_ps.cso");
CRT_PS :: string.[CRT_PS_SOURCE, CRT_PS_SIGNAL, CRT_PS_ENCODE, CRT_PS_DECODE, CRT_PS_PHOSPHOR, CRT_PS_BLUR_H, CRT_PS_BLUR_V, CRT_PS_HLINE, CRT_PS_SCREEN];
Crt_Pass :: enum s64 { SOURCE; SIGNAL; ENCODE; DECODE; PHOSPHOR; BLUR_H; BLUR_V; HLINE; SCREEN; }

Crt_Signal :: enum s32 { RGB; SVIDEO; COMPOSITE; RF; }   // RF: composite through the aerial socket
Crt_Mask :: enum s32 { NONE; GRILLE; SLOT; DOT; }

// A look: one TV, its connection and its tube.
Crt_Look :: struct {
    signal:        Crt_Signal;
    luma_us:       float;      // the signal's bandwidth: Gaussian sigmas in microseconds
    chroma_us:     float;
    spot:          float;      // the beam spot's horizontal sigma, console pixels
    beam_dark:     float;      // the scanline beam's sigma in lines, for black and for white
    beam_bright:   float;
    energy:        float;
    glow_px:       float;      // the glass's glow: sigma (console pixels), before and after the mask
    halation:      float;
    bloom:         float;
    persistence:   float;      // the phosphors' light left after a frame
    mask:          Crt_Mask;
    mask_strength: float;
    mask_comp:     float;      // how much of the mask's darkening is made up
    coarse_mask:   bool;       // a coarse pitch: the 3-pixel mask from 900 px high
    curvature:     [2] float;
    overscan:      float;      // the part of the picture the TV's bezel hides
    corner:        float;
    vignette:      float;
    whole_lines:   bool;       // the picture's height a whole number of output pixels per line
    white_k:       s32;        // the set's white point (kelvin)
    phosphor:      [3] float;  // R G B phosphor output (worn tubes lose blue first); 0 = 1
    converge_r:    [2] float;  // where the red beam lands against the green one (console pixels, lines)
    converge_b:    [2] float;
    ghost_px:      float;      // RF: the reflection's delay (console pixels) and strength, and snow
    ghost:         float;
    snow:          float;
}

CRT_LOOKS :: Crt_Look.[
    .{},   // off
    // A Sony Trinitron (Kirara Basso) on S-Video (S端子): aperture grille,
    // curved horizontally only.
    .{signal = .SVIDEO, luma_us = 0.05, chroma_us = 0.18, spot = 0.45, beam_dark = 0.22, beam_bright = 0.36, energy = 1,
      glow_px = 1.6, halation = 0.05, bloom = 0.10, persistence = 0.04, mask = .GRILLE, mask_strength = 0.45, mask_comp = 0.75,
      curvature = .[0, 0.035], overscan = 0.04, corner = 0.02, vignette = 0.12, white_k = 9300},
    // A living-room set on composite: slot mask, a curved tube, dot crawl.
    .{signal = .COMPOSITE, luma_us = 0.06, chroma_us = 0.25, spot = 0.5, beam_dark = 0.24, beam_bright = 0.40, energy = 1,
      glow_px = 2, halation = 0.08, bloom = 0.12, persistence = 0.06, mask = .SLOT, mask_strength = 0.45, mask_comp = 0.75,
      curvature = .[0.03, 0.045], overscan = 0.05, corner = 0.03, vignette = 0.2, white_k = 9300},
    // A Sony PVM on RGB: sharp, flat, the strongest scanlines.
    .{signal = .RGB, luma_us = 0.03, chroma_us = 0.03, spot = 0.38, beam_dark = 0.17, beam_bright = 0.30, energy = 1,
      glow_px = 1.2, halation = 0.02, bloom = 0.08, persistence = 0.02, mask = .GRILLE, mask_strength = 0.55, mask_comp = 0.8,
      overscan = 0, corner = 0.005, vignette = 0, whole_lines = true, white_k = 9300},
    // A European living-room set (Philips, Grundig) on RGB SCART: clean
    // colour, a white near 6500K, a coarse slot mask, gentle scanlines.
    .{signal = .RGB, luma_us = 0.05, chroma_us = 0.05, spot = 0.52, beam_dark = 0.27, beam_bright = 0.47, energy = 1.2,
      glow_px = 1.8, halation = 0.06, bloom = 0.10, persistence = 0.05, mask = .SLOT, mask_strength = 0.35, mask_comp = 1,
      coarse_mask = true, curvature = .[0.025, 0.035], overscan = 0.05, corner = 0.03, vignette = 0.10, white_k = 6500},
    // A 14-inch bedroom portable on composite: low sharpness, a coarse dot
    // mask, wide beams that hide the scanlines, a rounder tube.
    .{signal = .COMPOSITE, luma_us = 0.09, chroma_us = 0.32, spot = 0.62, beam_dark = 0.31, beam_bright = 0.53, energy = 1.25,
      glow_px = 2.4, halation = 0.10, bloom = 0.14, persistence = 0.06, mask = .DOT, mask_strength = 0.35, mask_comp = 1,
      coarse_mask = true, curvature = .[0.045, 0.06], overscan = 0.06, corner = 0.04, vignette = 0.15, white_k = 6500},
    // The same portable through the aerial socket (the PlayStation's RF
    // adapter): less detail still, a faint ghost and a little snow.
    .{signal = .RF, luma_us = 0.12, chroma_us = 0.40, spot = 0.66, beam_dark = 0.32, beam_bright = 0.55, energy = 1.25,
      glow_px = 2.6, halation = 0.11, bloom = 0.14, persistence = 0.06, mask = .DOT, mask_strength = 0.35, mask_comp = 1,
      coarse_mask = true, curvature = .[0.045, 0.06], overscan = 0.06, corner = 0.04, vignette = 0.16, white_k = 6500,
      ghost_px = 2.5, ghost = 0.10, snow = 0.025},
    // A mid-80s family set still in use in 1995: the blue phosphor worn
    // (warmer, yellower white), soft worn beams, red and blue beams a little
    // off (colour fringes), more glow and afterglow.
    .{signal = .COMPOSITE, luma_us = 0.08, chroma_us = 0.30, spot = 0.64, beam_dark = 0.31, beam_bright = 0.56, energy = 1.25,
      glow_px = 2.6, halation = 0.12, bloom = 0.16, persistence = 0.12, mask = .SLOT, mask_strength = 0.35, mask_comp = 1,
      coarse_mask = true, curvature = .[0.04, 0.055], overscan = 0.06, corner = 0.04, vignette = 0.20, white_k = 6500,
      phosphor = .[1, 0.95, 0.80], converge_r = .[0.35, 0.10], converge_b = .[-0.30, -0.10]},
    // A Commodore 1084S monitor on S-Video (luma/chroma): between a TV and
    // a PVM, a coarse dot mask, mild scanlines.
    .{signal = .SVIDEO, luma_us = 0.045, chroma_us = 0.16, spot = 0.50, beam_dark = 0.24, beam_bright = 0.42, energy = 1.2,
      glow_px = 1.8, halation = 0.06, bloom = 0.10, persistence = 0.04, mask = .DOT, mask_strength = 0.40, mask_comp = 1,
      coarse_mask = true, curvature = .[0.02, 0.03], overscan = 0.03, corner = 0.02, vignette = 0.08, white_k = 7000},
];

Crt_Constants :: struct {   // crt.hlsl's cbuffer Crt
    src, grid, signal, beam, glow, mask, geom, view, color_r, color_g, color_b, misc, conv, rf: [4] float32;
}

Crt_Target :: struct {
    tex: *ID3D11Texture2D;
    srv: *ID3D11ShaderResourceView;
    rtv: *ID3D11RenderTargetView;
    w, h: s64;
}

Crt :: struct {
    ready:   bool;
    vs:      *ID3D11VertexShader;
    ps:      [CRT_PS.count] *ID3D11PixelShader;
    sampler: *ID3D11SamplerState;
    cb:      *ID3D11Buffer;
    color:   [9] float;          // the tube's RGB to linear sRGB
    color_key: s64 = -1;         // the white point and phosphors it was made for
    source, comp, sig, glow_a, glow_b, hline: Crt_Target;
    lin:     [2] Crt_Target;     // linear light, this frame and the last (afterglow)
    cur:     s64;
    key:     u64;                // the source frame the signal passes hold
    look:    Crt_Preset;
    settings: u64;               // crt_settings_serial the signal passes ran with
    parity:  u32;                // the subcarrier's phase flips each frame
    frames:  u32;
}
crt: Crt;

crt_init :: () -> bool {
    c := *crt;
    if !ok(ID3D11Device_CreateVertexShader(device, CRT_VS_BYTECODE.data, xx CRT_VS_BYTECODE.count, null, *c.vs), "CreateVertexShader(crt)")  return false;
    for CRT_PS  if !ok(ID3D11Device_CreatePixelShader(device, it.data, xx it.count, null, *c.ps[it_index]), "CreatePixelShader(crt)")  return false;
    sd: D3D11_SAMPLER_DESC;
    sd.Filter = .MIN_MAG_MIP_LINEAR;
    sd.AddressU = .BORDER; sd.AddressV = .BORDER; sd.AddressW = .BORDER;   // black outside the picture
    sd.MaxLOD = 1000;
    if !ok(ID3D11Device_CreateSamplerState(device, *sd, *c.sampler), "CreateSamplerState(crt)")  return false;
    cb: D3D11_BUFFER_DESC;
    cb.ByteWidth = size_of(Crt_Constants);
    cb.Usage = .DYNAMIC; cb.BindFlags = .CONSTANT_BUFFER; cb.CPUAccessFlags = .WRITE;
    if !ok(ID3D11Device_CreateBuffer(device, *cb, null, *c.cb), "CreateBuffer(crt)")  return false;
    c.ready = true;
    return true;
}

// A white point (kelvin) as CIE xy: 9300K is NTSC-J's (x 0.2831, y 0.2971),
// the others on the daylight locus (CIE 15).
white_xy :: (kelvin: s32) -> float, float {
    if kelvin == 9300  return 0.2831, 0.2971;
    t := cast(float) kelvin;
    x: float;
    if t <= 7000  x = -4.6070e9 / (t * t * t) + 2.9678e6 / (t * t) + 0.09911e3 / t + 0.244063;
    else          x = -2.0064e9 / (t * t * t) + 1.9018e6 / (t * t) + 0.24748e3 / t + 0.237040;
    return x, -3 * x * x + 2.870 * x - 0.275;
}

// The tube's phosphors (SMPTE C, close to the P22 of Japanese sets) balanced
// to the set's white, as linear sRGB, white shown as the set showed it (not
// adapted to the screen's 6500K); `phosphor` scales each gun's output (a
// worn tube). The brightest channel of white is 1.
crt_color_matrix :: (kelvin: s32, phosphor: [3] float) -> [9] float {
    XY :: float.[0.630, 0.340, 0.310, 0.595, 0.155, 0.070];
    WHITE_X, WHITE_Y := white_xy(kelvin);
    XYZ_TO_SRGB :: float.[3.2404542, -1.5371385, -0.4985314, -0.9692660, 1.8760108, 0.0415560, 0.0556434, -0.2040259, 1.0572252];
    p: [9] float;   // columns: each primary's XYZ with Y = 1
    for i: 0..2 {
        x := XY[i * 2]; y := XY[i * 2 + 1];
        p[i] = x / y; p[3 + i] = 1; p[6 + i] = (1 - x - y) / y;
    }
    w := float.[WHITE_X / WHITE_Y, 1, (1 - WHITE_X - WHITE_Y) / WHITE_Y];
    inv := invert3(p);
    for col: 0..2 {
        s := inv[col * 3] * w[0] + inv[col * 3 + 1] * w[1] + inv[col * 3 + 2] * w[2];
        g := ifx phosphor[col] > 0 then phosphor[col] else 1;
        for row: 0..2  p[row * 3 + col] *= s * g;
    }
    m: [9] float;
    for row: 0..2 {
        for col: 0..2 {
            v: float;
            for k: 0..2  v += XYZ_TO_SRGB[row * 3 + k] * p[k * 3 + col];
            m[row * 3 + col] = v;
        }
    }
    top: float = 0;
    for row: 0..2  top = max(top, m[row * 3] + m[row * 3 + 1] + m[row * 3 + 2]);
    for * m  it.* /= top;
    return m;
}

invert3 :: (a: [9] float) -> [9] float {
    det := a[0] * (a[4] * a[8] - a[5] * a[7]) - a[1] * (a[3] * a[8] - a[5] * a[6]) + a[2] * (a[3] * a[7] - a[4] * a[6]);
    r: [9] float;
    r[0] = (a[4] * a[8] - a[5] * a[7]) / det; r[1] = (a[2] * a[7] - a[1] * a[8]) / det; r[2] = (a[1] * a[5] - a[2] * a[4]) / det;
    r[3] = (a[5] * a[6] - a[3] * a[8]) / det; r[4] = (a[0] * a[8] - a[2] * a[6]) / det; r[5] = (a[2] * a[3] - a[0] * a[5]) / det;
    r[6] = (a[3] * a[7] - a[4] * a[6]) / det; r[7] = (a[1] * a[6] - a[0] * a[7]) / det; r[8] = (a[0] * a[4] - a[1] * a[3]) / det;
    return r;
}

f4 :: (a: float, b: float, c: float, d: float) -> [4] float32 {
    r: [4] float32 = ---;
    r[0] = a; r[1] = b; r[2] = c; r[3] = d;
    return r;
}

// Make t a w x h float target (cleared) unless it already is; changed: new.
crt_target :: (t: *Crt_Target, w: s64, h: s64) -> ok: bool, changed: bool {
    if t.tex && t.w == w && t.h == h  return true, false;
    release(*t.rtv); release(*t.srv); release(*t.tex);
    t.w, t.h = w, h;
    if !make_texture(w, h, .R16G16B16A16_FLOAT, .RENDER_TARGET | .SHADER_RESOURCE, *t.tex, *t.srv, *t.rtv) {
        release(*t.rtv); release(*t.srv); release(*t.tex);
        return false, true;
    }
    black := float32.[0, 0, 0, 0];
    ID3D11DeviceContext_ClearRenderTargetView(ctx, t.rtv, *black);
    return true, true;
}

crt_draw :: (pass: Crt_Pass, a: *ID3D11ShaderResourceView, b: *ID3D11ShaderResourceView = null) {
    ID3D11DeviceContext_PSSetShader(ctx, crt.ps[cast(s64) pass], null, 0);
    srvs := (*ID3D11ShaderResourceView).[a, b];
    ID3D11DeviceContext_PSSetShaderResources(ctx, 0, 2, srvs.data);
    ID3D11DeviceContext_Draw(ctx, 3, 0);
    none: [2] *ID3D11ShaderResourceView;
    ID3D11DeviceContext_PSSetShaderResources(ctx, 0, 2, none.data);
}

crt_pass :: (pass: Crt_Pass, t: *Crt_Target, a: *ID3D11ShaderResourceView, b: *ID3D11ShaderResourceView = null) {
    vp := D3D11_VIEWPORT.{0, 0, cast(float32) t.w, cast(float32) t.h, 0, 1};
    ID3D11DeviceContext_RSSetViewports(ctx, 1, *vp);
    ID3D11DeviceContext_OMSetRenderTargets(ctx, 1, *t.rtv, null);   // before binding the inputs
    crt_draw(pass, a, b);
}

// The video mode's width as the TV sees it (capture_display's rule).
mode_width :: (w: s64) -> s64 {
    return ifx w <= 280 then 256 else ifx w <= 352 then 320 else ifx w <= 400 then 368 else ifx w <= 560 then 512 else 640;
}

// Draw the picture through the CRT into the back buffer. The source: a
// w x h console picture at the top left of view; key names the source
// frame (the signal passes run once per frame).
crt_present :: (view: *ID3D11ShaderResourceView, w: s64, h: s64, mode_w: s64, key: u64) {
    c := *crt;
    look := CRT_LOOKS[cast(s64) crt_preset];
    composite := look.signal == .COMPOSITE || look.signal == .RF;
    sig_w := ifx composite then w * 4 else w;

    // The 4:3 picture, letterboxed; for whole_lines a whole number of
    // output pixels per line (even scanlines).
    ww := cast(float) game_window.width; wh := cast(float) game_window.height;
    vw := ww; vh := ww * 3 / 4;
    if vh > wh { vh = wh; vw = wh * 4 / 3; }
    if look.whole_lines && vh >= cast(float) (2 * h) { vh = cast(float) ((cast(s64) vh / h) * h); vw = vh * 4 / 3; }
    vwi := cast(s64) vw; vhi := cast(s64) vh;
    if vwi <= 0 || vhi <= 0  return;

    all_ok := true;
    changed := false;
    fit :: (t: *Crt_Target, tw: s64, th: s64, all_ok: *bool, changed: *bool) {
        good, new := crt_target(t, tw, th);
        if !good  all_ok.* = false;
        if new  changed.* = true;
    }
    fit(*c.source, w, h, *all_ok, *changed);
    if composite  fit(*c.comp, sig_w, h, *all_ok, *changed);
    fit(*c.sig, sig_w, h, *all_ok, *changed);
    fit(*c.lin[0], sig_w, h, *all_ok, *changed);
    fit(*c.lin[1], sig_w, h, *all_ok, *changed);
    fit(*c.glow_a, w, h, *all_ok, *changed);
    fit(*c.glow_b, w, h, *all_ok, *changed);
    good := crt_target(*c.hline, vwi, h);
    if !all_ok || !good  return;

    div := cast(float) ifx mode_w <= 256 then 10 else ifx mode_w <= 320 then 8 else ifx mode_w <= 368 then 7 else ifx mode_w <= 512 then 5 else 4;
    mhz := 53.693175 / div;    // the GPU's dot clock (psx-spx "GPU Video Clock")
    run_signal := key != c.key || crt_preset != c.look || changed || crt_settings_serial != c.settings;
    if key != c.key  c.parity ^= 1;
    lines: float = ifx h > 256 then 2.0 else 1.0;   // 480 lines are interlaced fields of 240-line beams
    mask_kind: float = 0;
    if look.mask != .NONE && vh >= 900 {        // no mask below that: it would alias
        fine := vh < 1700 && !look.coarse_mask; // two-pixel triads below 4K
        if look.mask == .GRILLE     mask_kind = ifx fine then 2.0 else 1.0;
        else if look.mask == .SLOT  mask_kind = ifx fine then 4.0 else 3.0;
        else                        mask_kind = ifx fine then 6.0 else 5.0;
    }
    curv_x, curv_y: float;
    if crt_curvature { curv_x = look.curvature[0]; curv_y = look.curvature[1]; }

    k: Crt_Constants;
    k.src     = f4(0, 0, 0, xx c.parity);
    k.grid    = f4(xx w, xx h, xx sig_w, xx (sig_w / w));
    k.signal  = f4(15 / div, look.luma_us * mhz, look.chroma_us * mhz, 0);   // the subcarrier is 53.693175 MHz / 15
    k.beam    = f4(look.beam_dark * lines, look.beam_bright * lines, look.spot, look.energy);
    k.glow    = f4(look.glow_px, look.halation, look.bloom, look.persistence);
    k.mask    = f4(mask_kind, look.mask_strength, look.mask_comp, 0);
    k.geom    = f4(curv_x, curv_y, look.overscan, look.corner);
    k.view    = f4(vw, vh, look.vignette, 2.4);
    kelvin := crt_white_kelvin();
    color_key := ((cast(s64) kelvin) << 8) | cast(s64) crt_preset;
    if color_key != c.color_key { c.color = crt_color_matrix(kelvin, look.phosphor); c.color_key = color_key; }
    k.color_r = f4(c.color[0], c.color[1], c.color[2], 0);
    k.color_g = f4(c.color[3], c.color[4], c.color[5], 0);
    k.color_b = f4(c.color[6], c.color[7], c.color[8], 0);
    k.misc    = f4(xx (c.frames % 4096), 0, 0, 0);
    k.conv    = f4(look.converge_r[0], look.converge_r[1], look.converge_b[0], look.converge_b[1]);
    k.rf      = f4(look.ghost_px, look.ghost, look.snow, xx (key % 4096));
    c.frames += 1;
    mapped: D3D11_MAPPED_SUBRESOURCE;
    if FAILED(ID3D11DeviceContext_Map(ctx, c.cb, 0, .WRITE_DISCARD, 0, *mapped))  return;
    memcpy(mapped.pData, *k, size_of(Crt_Constants));
    ID3D11DeviceContext_Unmap(ctx, c.cb, 0);

    ID3D11DeviceContext_RSSetState(ctx, null);
    ID3D11DeviceContext_OMSetBlendState(ctx, null, null, 0xFFFF_FFFF);
    ID3D11DeviceContext_IASetPrimitiveTopology(ctx, .TRIANGLELIST);
    ID3D11DeviceContext_IASetInputLayout(ctx, null);
    ID3D11DeviceContext_VSSetShader(ctx, c.vs, null, 0);
    ID3D11DeviceContext_PSSetConstantBuffers(ctx, 0, 1, *c.cb);
    ID3D11DeviceContext_PSSetSamplers(ctx, 0, 1, *c.sampler);

    if run_signal {
        if crt_preset != c.look {   // another TV: no afterglow from the last one
            black := float32.[0, 0, 0, 0];
            for c.lin  ID3D11DeviceContext_ClearRenderTargetView(ctx, it.rtv, *black);
        }
        crt_pass(.SOURCE, *c.source, view);
        if composite {
            crt_pass(.ENCODE, *c.comp, c.source.srv);
            crt_pass(.DECODE, *c.sig, c.comp.srv);
        } else {
            crt_pass(.SIGNAL, *c.sig, c.source.srv);
        }
        prev := c.cur;
        c.cur = 1 - c.cur;
        crt_pass(.PHOSPHOR, *c.lin[c.cur], c.sig.srv, c.lin[prev].srv);
        crt_pass(.BLUR_H, *c.glow_a, c.lin[c.cur].srv);
        crt_pass(.BLUR_V, *c.glow_b, c.glow_a.srv);
        c.key = key;
        c.look = crt_preset;
        c.settings = crt_settings_serial;
    }
    crt_pass(.HLINE, *c.hline, c.lin[c.cur].srv);
    vp := D3D11_VIEWPORT.{TopLeftX = cast(float32) ((cast(s64) ww - vwi) / 2), TopLeftY = cast(float32) ((cast(s64) wh - vhi) / 2),
                          Width = cast(float32) vwi, Height = cast(float32) vhi, MinDepth = 0, MaxDepth = 1};
    ID3D11DeviceContext_RSSetViewports(ctx, 1, *vp);
    ID3D11DeviceContext_OMSetRenderTargets(ctx, 1, *rtv, null);
    crt_draw(.SCREEN, c.hline.srv, c.glow_b.srv);
}

// The frame through the CRT; false before the first frame.
crt_frame :: () -> bool {
    black := float32.[0, 0, 0, 1];
    if frame_w <= 0 || frame_h <= 0  return false;
    ID3D11DeviceContext_ClearRenderTargetView(ctx, rtv, *black);
    crt_present(texture_view, frame_w, frame_h, frame_w, shown_serial);
    return true;
}

#scope_export

// The TV settings (the settings page, Esc; F4 cycles the TV, Shift+F4 the
// curvature, F5 the colour temperature; tkn play --crt NAME).
Crt_Preset :: enum s32 { OFF; TRINITRON; TV; PVM; PAL; PORTABLE; RF; AGED; C1084; }
CRT_PRESET_NAMES :: string.["off", "trinitron", "tv", "pvm", "pal", "portable", "rf", "aged", "1084s"];
CRT_PRESET_TITLES :: string.["Off", "Trinitron, S-Video", "Japanese TV, composite", "Sony PVM, RGB",
                             "European TV, RGB SCART", "Bedroom portable, composite", "Bedroom portable, RF",
                             "Old family TV, composite", "Commodore 1084S, S-Video"];
CRT_PRESET_ABOUT :: string.[
    "The game's picture as it is, pixel for pixel.",
    "A Sony Trinitron on S-Video: aperture grille, sharp and bright.",
    "A Japanese living-room set on composite: slot mask, dot crawl.",
    "A Sony PVM studio monitor on RGB: flat, with the strongest scanlines.",
    "A European set on RGB SCART: clean colour, a warm white, gentle scanlines.",
    "A 14-inch bedroom portable: soft, a coarse dot mask, a rounder tube.",
    "The portable through the aerial socket: the softest, a faint ghost and snow.",
    "A mid-80s family set: worn phosphors, warm and soft, colour fringes.",
    "A Commodore 1084S monitor: between a TV and a PVM, a coarse dot mask.",
];
crt_preset: Crt_Preset;
crt_curvature := true;     // Shift+F4

// The colour temperature: the TV's own white, or one chosen for every TV
// (Japanese sets had a cool/medium/warm setting too). F5 cycles it.
Crt_White :: enum s32 { TV; K9300; K7500; K6500; }
CRT_WHITE_NAMES :: string.["tv", "9300", "7500", "6500"];
crt_white: Crt_White;

crt_settings_serial: u64;   // changes with any setting the signal passes use

crt_white_kelvin :: () -> s32 {
    if crt_white == {
      case .K9300; return 9300;
      case .K7500; return 7500;
      case .K6500; return 6500;
    }
    k := CRT_LOOKS[cast(s64) crt_preset].white_k;
    return ifx k then k else 9300;
}

crt_white_title :: (w: Crt_White) -> string {
    if w == {
      case .K9300; return "9300K, cool";
      case .K7500; return "7500K";
      case .K6500; return "6500K, warm";
    }
    return tprint("The TV's own (%K)", ifx crt_preset == .OFF then 9300 else CRT_LOOKS[cast(s64) crt_preset].white_k);
}

crt_preset_from_name :: (name: string) -> Crt_Preset, bool {
    for CRT_PRESET_NAMES  if it == name  return cast(Crt_Preset) it_index, true;
    return .OFF, false;
}

crt_white_from_name :: (name: string) -> Crt_White, bool {
    for CRT_WHITE_NAMES  if it == name  return cast(Crt_White) it_index, true;
    return .TV, false;
}

// Changing the settings (the settings page and the function keys).
crt_set_preset :: (p: Crt_Preset) {
    crt_preset = p;
    crt_settings_serial += 1;
    print("CRT: %\n", CRT_PRESET_TITLES[cast(s64) p]);
}

crt_set_white :: (w: Crt_White) {
    crt_white = w;
    crt_settings_serial += 1;
    print("Colour temperature: %\n", crt_white_title(w));
}

crt_set_curvature :: (on: bool) {
    crt_curvature = on;
    crt_settings_serial += 1;
    print("CRT curvature: %\n", ifx on then "on" else "off");
}

present_init :: (hwnd: HWND) -> bool {
    levels := D3D_FEATURE_LEVEL.[._11_0, ._10_1, ._10_0];
    hr: HRESULT;
    for driver: D3D_DRIVER_TYPE.[.HARDWARE, .WARP] {
        hr = D3D11CreateDevice(null, driver, null, .BGRA_SUPPORT, levels.data, levels.count, D3D11_SDK_VERSION, *device, null, *ctx);
        if SUCCEEDED(hr)  break;
    }
    if !ok(hr, "D3D11CreateDevice")  return false;

    factory: *IDXGIFactory2;
    {
        dxgi_device: *IDXGIDevice;
        adapter: *IDXGIAdapter;
        if !ok(IUnknown_QueryInterface(device, *uid(IDXGIDevice_UUID), xx *dxgi_device), "IDXGIDevice")  return false;
        defer IUnknown_Release(dxgi_device);
        if !ok(IDXGIDevice_GetAdapter(dxgi_device, *adapter), "GetAdapter")  return false;
        defer IUnknown_Release(adapter);
        if !ok(IDXGIObject_GetParent(adapter, *uid(IDXGIFactory2_UUID), xx *factory), "IDXGIFactory2")  return false;
    }
    defer IUnknown_Release(factory);

    desc: DXGI_SWAP_CHAIN_DESC1;
    desc.Format = .B8G8R8A8_UNORM;
    desc.SampleDesc.Count = 1;
    desc.BufferUsage = .RENDER_TARGET_OUTPUT;
    desc.BufferCount = 2;
    desc.Scaling = .STRETCH;
    desc.AlphaMode = .IGNORE;
    desc.SwapEffect = .FLIP_DISCARD;
    hr = IDXGIFactory2_CreateSwapChainForHwnd(factory, device, hwnd, *desc, null, null, *swap_chain);
    if FAILED(hr) {
        desc.SwapEffect = .FLIP_SEQUENTIAL;
        hr = IDXGIFactory2_CreateSwapChainForHwnd(factory, device, hwnd, *desc, null, null, *swap_chain);
    }
    if !ok(hr, "CreateSwapChainForHwnd")  return false;
    IDXGIFactory_MakeWindowAssociation(factory, hwnd, cast(u32) DXGI_MWA.NO_ALT_ENTER);
    if !create_target()  return false;

    if !ok(ID3D11Device_CreateVertexShader(device, VS_BYTECODE.data, xx VS_BYTECODE.count, null, *vs), "CreateVertexShader")  return false;
    if !ok(ID3D11Device_CreatePixelShader(device, PS_BYTECODE.data, xx PS_BYTECODE.count, null, *ps), "CreatePixelShader")  return false;

    td: D3D11_TEXTURE2D_DESC;
    td.Width = FRAME_MAX_W; td.Height = FRAME_MAX_H;
    td.MipLevels = 1; td.ArraySize = 1;
    td.Format = .B8G8R8A8_UNORM;
    td.SampleDesc.Count = 1;
    td.Usage = .DYNAMIC;
    td.BindFlags = .SHADER_RESOURCE;
    td.CPUAccessFlags = .WRITE;
    if !ok(ID3D11Device_CreateTexture2D(device, *td, null, *texture), "CreateTexture2D")  return false;
    if !ok(ID3D11Device_CreateShaderResourceView(device, texture, null, *texture_view), "CreateShaderResourceView")  return false;

    sd: D3D11_SAMPLER_DESC;
    sd.Filter = .MIN_MAG_MIP_POINT;
    sd.AddressU = .CLAMP; sd.AddressV = .CLAMP; sd.AddressW = .CLAMP;
    sd.MaxLOD = 1000;
    if !ok(ID3D11Device_CreateSamplerState(device, *sd, *point_sampler), "CreateSamplerState")  return false;

    cb: D3D11_BUFFER_DESC;
    cb.ByteWidth = size_of(Present_Constants);
    cb.Usage = .DYNAMIC;
    cb.BindFlags = .CONSTANT_BUFFER;
    cb.CPUAccessFlags = .WRITE;
    if !ok(ID3D11Device_CreateBuffer(device, *cb, null, *constants), "CreateBuffer")  return false;
    copy = NewArray(FRAME_MAX_W * FRAME_MAX_H, u32);
    if !crt_init()  print("The CRT display is unavailable.\n");
    if !overlay_init(device)  print("The settings page is unavailable.\n");
    return true;
}

// The function keys: change a setting and say so on screen.
present_next_crt :: () {
    crt_set_preset(cast(Crt_Preset) ((cast(s64) crt_preset + 1) % CRT_PRESET_NAMES.count));
    game_notify("TV", CRT_PRESET_TITLES[cast(s64) crt_preset]);
}

present_toggle_curvature :: () {
    crt_set_curvature(!crt_curvature);
    game_notify("Screen curvature", ifx crt_curvature then "On" else "Off");
}

present_next_white :: () {
    crt_set_white(cast(Crt_White) ((cast(s64) crt_white + 1) % CRT_WHITE_NAMES.count));
    game_notify("Colour temperature", crt_white_title(crt_white));
}

// Draw the latest frame.
present_frame :: () {
    if game_window.resized {
        game_window.resized = false;
        release(*rtv);
        if game_window.width > 0 && game_window.height > 0 {
            IDXGISwapChain_ResizeBuffers(swap_chain, 0, cast(u32) game_window.width, cast(u32) game_window.height, .UNKNOWN, 0);
            create_target();
        }
    }
    if !rtv  return;

    s := *runtime.screen;
    lock(*s.lock);
    fresh := s.latest.serial != shown_serial;
    if fresh {
        shown_serial = s.latest.serial;
        frame_w = s.latest.w; frame_h = s.latest.h;
        memcpy(copy.data, s.latest.pixels.data, FRAME_MAX_W * frame_h * 4);
    }
    unlock(*s.lock);

    mapped: D3D11_MAPPED_SUBRESOURCE;
    if fresh {
        if SUCCEEDED(ID3D11DeviceContext_Map(ctx, texture, 0, .WRITE_DISCARD, 0, *mapped)) {
            for y: 0..cast(s64) frame_h - 1  memcpy(cast(*u8) mapped.pData + y * cast(s64) mapped.RowPitch, copy.data + y * FRAME_MAX_W, cast(s64) frame_w * 4);
            ID3D11DeviceContext_Unmap(ctx, texture, 0);
        }
    }
    if crt_preset != .OFF && crt.ready && crt_frame() {
        overlay_draw(ctx, rtv, game_window.width, game_window.height);   // the settings page and notifications
        IDXGISwapChain_Present(swap_chain, 1, 0);
        return;
    }
    c: Present_Constants;
    c.uv_scale = .[cast(float32) frame_w / FRAME_MAX_W, cast(float32) frame_h / FRAME_MAX_H];
    if SUCCEEDED(ID3D11DeviceContext_Map(ctx, constants, 0, .WRITE_DISCARD, 0, *mapped)) {
        memcpy(mapped.pData, *c, size_of(Present_Constants));
        ID3D11DeviceContext_Unmap(ctx, constants, 0);
    }

    black := float32.[0, 0, 0, 1];
    ID3D11DeviceContext_ClearRenderTargetView(ctx, rtv, *black);
    ww := cast(float32) game_window.width; wh := cast(float32) game_window.height;
    vw := ww; vh := ww * 3 / 4;
    if vh > wh { vh = wh; vw = wh * 4 / 3; }
    vp := D3D11_VIEWPORT.{TopLeftX = (ww - vw) / 2, TopLeftY = (wh - vh) / 2, Width = vw, Height = vh, MinDepth = 0, MaxDepth = 1};
    ID3D11DeviceContext_RSSetViewports(ctx, 1, *vp);
    ID3D11DeviceContext_RSSetState(ctx, null);
    ID3D11DeviceContext_OMSetBlendState(ctx, null, null, 0xFFFF_FFFF);
    ID3D11DeviceContext_OMSetRenderTargets(ctx, 1, *rtv, null);
    ID3D11DeviceContext_IASetPrimitiveTopology(ctx, .TRIANGLELIST);
    ID3D11DeviceContext_IASetInputLayout(ctx, null);
    ID3D11DeviceContext_VSSetShader(ctx, vs, null, 0);
    ID3D11DeviceContext_PSSetShader(ctx, ps, null, 0);
    ID3D11DeviceContext_VSSetConstantBuffers(ctx, 0, 1, *constants);
    ID3D11DeviceContext_PSSetShaderResources(ctx, 0, 1, *texture_view);
    ID3D11DeviceContext_PSSetSamplers(ctx, 0, 1, *point_sampler);
    ID3D11DeviceContext_Draw(ctx, 3, 0);
    none: *ID3D11ShaderResourceView;
    ID3D11DeviceContext_PSSetShaderResources(ctx, 0, 1, *none);
    overlay_draw(ctx, rtv, game_window.width, game_window.height);   // the settings page and notifications
    IDXGISwapChain_Present(swap_chain, 1, 0);
}
