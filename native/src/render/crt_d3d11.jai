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
    vw, vh := crt_picture_size(*look, dest_w, dest_h, h);
    vwi := cast(s64) vw; vhi := cast(s64) vh;
    ww := cast(float) dest_w; wh := cast(float) dest_h;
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

    run_signal := key != c.key || look_id != c.look || changed || serial != c.settings;
    if key != c.key  c.parity ^= 1;
    color_key := ((cast(s64) kelvin) << 8) | look_id;
    if color_key != c.color_key || c.settings != serial { c.color = crt_color_matrix(kelvin, look.phosphor); c.color_key = color_key; }
    k := crt_constants(*look, w, h, sig_w, mode_w, vw, vh, c.parity, c.frames, key, curvature, c.color);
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
