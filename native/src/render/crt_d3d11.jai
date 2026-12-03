// The CRT display's pipeline (crt.hlsl; docs/native-port.md "CRT display"),
// on any D3D11 device: the game's presenter (present_d3d11.jai) draws the
// game through it into its back buffer, the launcher's live preview
// (app/src/ui/desk/apps/crt_preview.jai) a picture into a texture. One
// pipeline a process; crt_init binds it to a device (again after a
// device loss).

#scope_file

ok :: (hr: HRESULT, what: string) -> bool {
    if SUCCEEDED(hr)  return true;
    print("% failed: 0x%\n", what, formatInt(cast,no_check(u32) hr, base = 16));
    return false;
}

release :: (p: **$T) { if p.* { IUnknown_Release(p.*); p.* = null; } }

make_texture :: (w: s64, h: s64, format: DXGI_FORMAT, bind: D3D11_BIND_FLAG, tex: **ID3D11Texture2D, srv: **ID3D11ShaderResourceView = null, rt: **ID3D11RenderTargetView = null) -> bool {
    td: D3D11_TEXTURE2D_DESC;
    td.Width = cast(u32) w; td.Height = cast(u32) h;
    td.MipLevels = 1; td.ArraySize = 1;
    td.Format = format;
    td.SampleDesc.Count = 1;
    td.Usage = .DEFAULT;
    td.BindFlags = bind;
    if !ok(ID3D11Device_CreateTexture2D(crt.device, *td, null, tex), "CreateTexture2D")  return false;
    if srv && !ok(ID3D11Device_CreateShaderResourceView(crt.device, tex.*, null, srv), "CreateShaderResourceView")  return false;
    if rt && !ok(ID3D11Device_CreateRenderTargetView(crt.device, tex.*, null, rt), "CreateRenderTargetView")  return false;
    return true;
}

// The CRT display (crt.hlsl; docs/native-port.md "CRT display"): a chain of
// full-target passes over the shown picture, then the screen pass into the
// back buffer. It only reads the frame: Authentic stays pixel-exact.
CRT_VS_BYTECODE :: #run,host -> string {   // on the compiling machine, so a cross-compile works
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../.build/gen/crt_vs.cso", #filepath));
    assert(ok, "Missing crt_vs.cso (built by native/build.jai)");
    return data;
};
CRT_PS_SOURCE :: #run,host -> string {   // on the compiling machine, so a cross-compile works
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../.build/gen/crt_source_ps.cso", #filepath));
    assert(ok, "Missing crt_source_ps.cso (built by native/build.jai)");
    return data;
};
CRT_PS_SIGNAL :: #run,host -> string {   // on the compiling machine, so a cross-compile works
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../.build/gen/crt_signal_ps.cso", #filepath));
    assert(ok, "Missing crt_signal_ps.cso (built by native/build.jai)");
    return data;
};
CRT_PS_ENCODE :: #run,host -> string {   // on the compiling machine, so a cross-compile works
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../.build/gen/crt_encode_ps.cso", #filepath));
    assert(ok, "Missing crt_encode_ps.cso (built by native/build.jai)");
    return data;
};
CRT_PS_DECODE :: #run,host -> string {   // on the compiling machine, so a cross-compile works
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../.build/gen/crt_decode_ps.cso", #filepath));
    assert(ok, "Missing crt_decode_ps.cso (built by native/build.jai)");
    return data;
};
CRT_PS_PHOSPHOR :: #run,host -> string {   // on the compiling machine, so a cross-compile works
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../.build/gen/crt_phosphor_ps.cso", #filepath));
    assert(ok, "Missing crt_phosphor_ps.cso (built by native/build.jai)");
    return data;
};
CRT_PS_BLUR_H :: #run,host -> string {   // on the compiling machine, so a cross-compile works
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../.build/gen/crt_blur_h_ps.cso", #filepath));
    assert(ok, "Missing crt_blur_h_ps.cso (built by native/build.jai)");
    return data;
};
CRT_PS_BLUR_V :: #run,host -> string {   // on the compiling machine, so a cross-compile works
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../.build/gen/crt_blur_v_ps.cso", #filepath));
    assert(ok, "Missing crt_blur_v_ps.cso (built by native/build.jai)");
    return data;
};
CRT_PS_HLINE :: #run,host -> string {   // on the compiling machine, so a cross-compile works
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../.build/gen/crt_hline_ps.cso", #filepath));
    assert(ok, "Missing crt_hline_ps.cso (built by native/build.jai)");
    return data;
};
CRT_PS_SCREEN :: #run,host -> string {   // on the compiling machine, so a cross-compile works
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../.build/gen/crt_screen_ps.cso", #filepath));
    assert(ok, "Missing crt_screen_ps.cso (built by native/build.jai)");
    return data;
};
CRT_PS :: string.[CRT_PS_SOURCE, CRT_PS_SIGNAL, CRT_PS_ENCODE, CRT_PS_DECODE, CRT_PS_PHOSPHOR, CRT_PS_BLUR_H, CRT_PS_BLUR_V, CRT_PS_HLINE, CRT_PS_SCREEN];
Crt_Pass :: enum s64 { SOURCE; SIGNAL; ENCODE; DECODE; PHOSPHOR; BLUR_H; BLUR_V; HLINE; SCREEN; }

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
    device:  *ID3D11Device;      // whoever drew with it: the game's presenter, or the launcher (its preview)
    ctx:     *ID3D11DeviceContext;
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
    look:    s64 = -1;           // the look_id the signal passes ran with
    settings: u64;               // crt_settings_serial the signal passes ran with
    parity:  u32;                // the subcarrier's phase flips each frame
    frames:  u32;
}
crt: Crt;

#scope_export
crt_init :: (device: *ID3D11Device, ctx: *ID3D11DeviceContext) -> bool {
    c := *crt;
    c.device = device;
    c.ctx = ctx;
    if !ok(ID3D11Device_CreateVertexShader(crt.device, CRT_VS_BYTECODE.data, xx CRT_VS_BYTECODE.count, null, *c.vs), "CreateVertexShader(crt)")  return false;
    for CRT_PS  if !ok(ID3D11Device_CreatePixelShader(crt.device, it.data, xx it.count, null, *c.ps[it_index]), "CreatePixelShader(crt)")  return false;
    sd: D3D11_SAMPLER_DESC;
    sd.Filter = .MIN_MAG_MIP_LINEAR;
    sd.AddressU = .BORDER; sd.AddressV = .BORDER; sd.AddressW = .BORDER;   // black outside the picture
    sd.MaxLOD = 1000;
    if !ok(ID3D11Device_CreateSamplerState(crt.device, *sd, *c.sampler), "CreateSamplerState(crt)")  return false;
    cb: D3D11_BUFFER_DESC;
    cb.ByteWidth = size_of(Crt_Constants);
    cb.Usage = .DYNAMIC; cb.BindFlags = .CONSTANT_BUFFER; cb.CPUAccessFlags = .WRITE;
    if !ok(ID3D11Device_CreateBuffer(crt.device, *cb, null, *c.cb), "CreateBuffer(crt)")  return false;
    c.ready = true;
    return true;
}

crt_ready :: () -> bool { return crt.ready; }
crt_device :: () -> *ID3D11Device { return crt.device; }
#scope_file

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
    ID3D11DeviceContext_ClearRenderTargetView(crt.ctx, t.rtv, *black);
    return true, true;
}

crt_draw :: (pass: Crt_Pass, a: *ID3D11ShaderResourceView, b: *ID3D11ShaderResourceView = null) {
    ID3D11DeviceContext_PSSetShader(crt.ctx, crt.ps[cast(s64) pass], null, 0);
    srvs := (*ID3D11ShaderResourceView).[a, b];
    ID3D11DeviceContext_PSSetShaderResources(crt.ctx, 0, 2, srvs.data);
    ID3D11DeviceContext_Draw(crt.ctx, 3, 0);
    none: [2] *ID3D11ShaderResourceView;
    ID3D11DeviceContext_PSSetShaderResources(crt.ctx, 0, 2, none.data);
}

crt_pass :: (pass: Crt_Pass, t: *Crt_Target, a: *ID3D11ShaderResourceView, b: *ID3D11ShaderResourceView = null) {
    vp := D3D11_VIEWPORT.{0, 0, cast(float32) t.w, cast(float32) t.h, 0, 1};
    ID3D11DeviceContext_RSSetViewports(crt.ctx, 1, *vp);
    ID3D11DeviceContext_OMSetRenderTargets(crt.ctx, 1, *t.rtv, null);   // before binding the inputs
    crt_draw(pass, a, b);
}

#scope_export
// The video mode's width as the TV sees it (capture_display's rule).
mode_width :: (w: s64) -> s64 {
    return ifx w <= 280 then 256 else ifx w <= 352 then 320 else ifx w <= 400 then 368 else ifx w <= 560 then 512 else 640;
}

// Draw the picture through the CRT into `dest` (dest_w x dest_h, cleared
// by the caller), 4:3 and letterboxed. The source: a w x h console picture
// at the top left of view; key names the source frame (the signal passes
// run once per frame). The look, its id (another id clears the afterglow),
// `serial` (changes with any setting), the curvature switch and the white
// point are the caller's: the game's settings, or the launcher's preview.
crt_present :: (view: *ID3D11ShaderResourceView, w: s64, h: s64, mode_w: s64, key: u64,
                look_in: *Crt_Look, look_id: s64, serial: u64, curvature: bool, kelvin: s32,
                dest: *ID3D11RenderTargetView, dest_w: s64, dest_h: s64) {
    c := *crt;
    look := look_in.*;
    composite := look.signal == .COMPOSITE || look.signal == .RF;
    sig_w := ifx composite then w * 4 else w;

    // The 4:3 picture, letterboxed; for whole_lines a whole number of
    // output pixels per line (even scanlines).
    ww := cast(float) dest_w; wh := cast(float) dest_h;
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
    run_signal := key != c.key || look_id != c.look || changed || serial != c.settings;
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
    if curvature && !look.flat { curv_x = look.curvature[0]; curv_y = look.curvature[1]; }

    k: Crt_Constants;
    k.src     = f4(0, 0, 0, xx c.parity);
    k.grid    = f4(xx w, xx h, xx sig_w, xx (sig_w / w));
    k.signal  = f4(15 / div, look.luma_us * mhz, look.chroma_us * mhz, 0);   // the subcarrier is 53.693175 MHz / 15
    k.beam    = f4(look.beam_dark * lines, look.beam_bright * lines, look.spot, look.energy);
    k.glow    = f4(look.glow_px, look.halation, look.bloom, look.persistence);
    k.mask    = f4(mask_kind, look.mask_strength, look.mask_comp, 0);
    k.geom    = f4(curv_x, curv_y, look.overscan, look.corner);
    k.view    = f4(vw, vh, look.vignette, 2.4);
    color_key := ((cast(s64) kelvin) << 8) | look_id;
    if color_key != c.color_key || c.settings != serial { c.color = crt_color_matrix(kelvin, look.phosphor); c.color_key = color_key; }
    k.color_r = f4(c.color[0], c.color[1], c.color[2], 0);
    k.color_g = f4(c.color[3], c.color[4], c.color[5], 0);
    k.color_b = f4(c.color[6], c.color[7], c.color[8], 0);
    k.misc    = f4(xx (c.frames % 4096), 0, 0, 0);
    k.conv    = f4(look.converge_r[0], look.converge_r[1], look.converge_b[0], look.converge_b[1]);
    k.rf      = f4(look.ghost_px, look.ghost, look.snow, xx (key % 4096));
    c.frames += 1;
    mapped: D3D11_MAPPED_SUBRESOURCE;
    if FAILED(ID3D11DeviceContext_Map(crt.ctx, c.cb, 0, .WRITE_DISCARD, 0, *mapped))  return;
    memcpy(mapped.pData, *k, size_of(Crt_Constants));
    ID3D11DeviceContext_Unmap(crt.ctx, c.cb, 0);

    ID3D11DeviceContext_RSSetState(crt.ctx, null);
    ID3D11DeviceContext_OMSetBlendState(crt.ctx, null, null, 0xFFFF_FFFF);
    ID3D11DeviceContext_IASetPrimitiveTopology(crt.ctx, .TRIANGLELIST);
    ID3D11DeviceContext_IASetInputLayout(crt.ctx, null);
    ID3D11DeviceContext_VSSetShader(crt.ctx, c.vs, null, 0);
    ID3D11DeviceContext_PSSetConstantBuffers(crt.ctx, 0, 1, *c.cb);
    ID3D11DeviceContext_PSSetSamplers(crt.ctx, 0, 1, *c.sampler);

    if run_signal {
        if look_id != c.look {   // another TV: no afterglow from the last one
            black := float32.[0, 0, 0, 0];
            for c.lin  ID3D11DeviceContext_ClearRenderTargetView(crt.ctx, it.rtv, *black);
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
        c.look = look_id;
        c.settings = serial;
    }
    crt_pass(.HLINE, *c.hline, c.lin[c.cur].srv);
    vp := D3D11_VIEWPORT.{TopLeftX = cast(float32) ((cast(s64) ww - vwi) / 2), TopLeftY = cast(float32) ((cast(s64) wh - vhi) / 2),
                          Width = cast(float32) vwi, Height = cast(float32) vhi, MinDepth = 0, MaxDepth = 1};
    ID3D11DeviceContext_RSSetViewports(crt.ctx, 1, *vp);
    ID3D11DeviceContext_OMSetRenderTargets(crt.ctx, 1, *dest, null);
    crt_draw(.SCREEN, c.hline.srv, c.glow_b.srv);
}

// Lets go of everything made on the device (before a device loss is
// rebuilt, or when the launcher's preview closes for good).
crt_release :: () {
    c := *crt;
    if !c.device  return;
    targets := (*Crt_Target).[*c.source, *c.comp, *c.sig, *c.glow_a, *c.glow_b, *c.hline, *c.lin[0], *c.lin[1]];
    for targets { release(*it.rtv); release(*it.srv); release(*it.tex); it.w, it.h = 0, 0; }
    for * c.ps  release(it);
    release(*c.vs);
    release(*c.sampler);
    release(*c.cb);
    c.* = .{};
}
